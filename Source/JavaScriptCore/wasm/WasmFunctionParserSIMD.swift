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
// PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
// CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
// EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
// PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
// PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
// OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
// OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

#if _pointerBitWidth(_64)

internal import JSCSwiftBoundary

internal enum WasmSIMDOpTables {
    static let simdOpTable: InlineArray<276, UInt16> = [
        0x0405, 0x000a, 0x000a, 0x000a, 0x000a, 0x000a, 0x000a, 0x0006, 0x0106, 0x0206, 0x0306, 0x0007, 0x0001, 0x002c, 0x0033, 0x0022,
        0x0042, 0x0062, 0x0082, 0x00a2, 0x00c2, 0x002d, 0x002d, 0x002e, 0x004d, 0x004d, 0x004e, 0x006d, 0x006e, 0x008d, 0x008e, 0x00ad,
        0x00ae, 0x00cd, 0x00ce, 0x0012, 0x0012, 0x0012, 0x0012, 0x0012, 0x0012, 0x0012, 0x0012, 0x0012, 0x0012, 0x0012, 0x0012, 0x0012,
        0x0012, 0x0012, 0x0012, 0x0012, 0x0012, 0x0012, 0x0012, 0x0012, 0x0012, 0x0012, 0x0012, 0x0012, 0x0012, 0x0012, 0x0012, 0x0012,
        0x0012, 0x0012, 0x0012, 0x0012, 0x0012, 0x0012, 0x0012, 0x0012, 0x0012, 0x0012, 0x0012, 0x0012, 0x0012, 0x0010, 0x0013, 0x0013,
        0x0013, 0x0013, 0x0011, 0x000f, 0x0008, 0x0108, 0x0208, 0x0308, 0x0009, 0x0109, 0x0209, 0x0309, 0x020b, 0x030b, 0x0010, 0x0010,
        0x0010, 0x0010, 0x0010, 0x000f, 0x000f, 0x0013, 0x0013, 0x0010, 0x0010, 0x0010, 0x0010, 0x0023, 0x0023, 0x0023, 0x0013, 0x0013,
        0x0013, 0x0013, 0x0013, 0x0013, 0x0010, 0x0010, 0x0013, 0x0013, 0x0013, 0x0013, 0x0010, 0x0013, 0x0010, 0x0010, 0x0010, 0x0010,
        0x0010, 0x0010, 0x0013, 0x000f, 0x000f, 0x0013, 0x0013, 0x0010, 0x0010, 0x0010, 0x0010, 0x0043, 0x0043, 0x0043, 0x0013, 0x0013,
        0x0013, 0x0013, 0x0013, 0x0013, 0x0010, 0x0013, 0x0013, 0x0013, 0x0013, 0x0013, 0x0000, 0x0013, 0x0044, 0x0044, 0x0044, 0x0044,
        0x0010, 0x0010, 0x0000, 0x000f, 0x000f, 0x0000, 0x0000, 0x0010, 0x0010, 0x0010, 0x0010, 0x0063, 0x0063, 0x0063, 0x0013, 0x0000,
        0x0000, 0x0013, 0x0000, 0x0000, 0x0000, 0x0013, 0x0013, 0x0013, 0x0013, 0x0013, 0x0013, 0x0000, 0x0064, 0x0064, 0x0064, 0x0064,
        0x0010, 0x0010, 0x0000, 0x000f, 0x000f, 0x0000, 0x0000, 0x0010, 0x0010, 0x0010, 0x0010, 0x0083, 0x0083, 0x0083, 0x0013, 0x0000,
        0x0000, 0x0013, 0x0000, 0x0000, 0x0000, 0x0013, 0x0012, 0x0012, 0x0012, 0x0012, 0x0012, 0x0012, 0x0084, 0x0084, 0x0084, 0x0084,
        0x0010, 0x0010, 0x0000, 0x0010, 0x0013, 0x0013, 0x0013, 0x0013, 0x0013, 0x0013, 0x0013, 0x0013, 0x0010, 0x0010, 0x0000, 0x0010,
        0x0013, 0x0013, 0x0013, 0x0013, 0x0013, 0x0013, 0x0013, 0x0013, 0x0010, 0x0010, 0x0010, 0x0010, 0x0010, 0x0010, 0x0010, 0x0010,
        0x0833, 0x0810, 0x0810, 0x0810, 0x0810, 0x0814, 0x0814, 0x0814, 0x0814, 0x0811, 0x0811, 0x0811, 0x0811, 0x0813, 0x0813, 0x0813,
        0x0813, 0x0813, 0x0813, 0x0814,
    ]
}

extension WasmFunctionParser where Consumer: ~Copyable {
    private static var simdEnabledMask: UInt32 {
        UInt32(JSC.Wasm.WasmFunctionContextFlagHasB3JIT.rawValue | JSC.Wasm.WasmFunctionContextFlagUseWasmSIMD.rawValue)
    }

    @inline(never)
    private mutating func failSIMDDisabled() -> WasmFunctionParseError {
        if !hasB3JIT {
            return fail("wasm-simd is not supported")
        }
        return fail("wasm-simd is not enabled")
    }

    // MARK: - SIMD (0xFD)

    mutating func parseSIMDExpression(
        isReachable: Bool = true,
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        if (contextInfo.flags & Self.simdEnabledMask) != Self.simdEnabledMask {
            throw failSIMDDisabled()
        }

        try notifyUsesSIMD(consumer: &consumer)

        guard let extOp = reader.parseVarUInt32() else {
            throw fail("can't parse wasm extended opcode")
        }
        currentExtOp = extOp

        let packed: UInt16 = extOp < 276 ? WasmSIMDOpTables.simdOpTable[Int(extOp)] : 0
        guard packed != 0 else {
            throw fail("invalid extended simd op \(extOp)")
        }

        if dumpOpcodeStatistics {
            sink.incrementSIMDOpcodeCount(extOp)
        }

        if (packed & 0x0800) != 0 {
            guard useWasmRelaxedSIMD else {
                throw fail("relaxed simd instructions not supported")
            }
        }

        try parseSIMDOperation(
            extOp: extOp,
            decoded: Self.decodePackedSIMD(packed),
            isReachable: isReachable,
            consumer: &consumer,
            sink: &sink
        )
    }

    @inline(always)
    private mutating func parseSIMDOperation(
        extOp: UInt32,
        decoded: SIMDOpDescriptor,
        isReachable: Bool,
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        switch decoded.shape {
        case .const:
            guard let (low, high) = reader.parseImmByteArray16() else {
                throw fail("can't parse 128-bit vector constant")
            }
            guard isReachable else { return }
            try consumer.onSIMDConst(extOp: extOp, low: low, high: high, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
            expressionStack.push(WasmTypedExpr(type: .v128))

        case .splat:
            guard isReachable else { return }
            let scalar = try popExpr("select condition")
            guard Self.matchesSIMDSplatType(scalar.type, lane: decoded.lane) else {
                throw validationFail("Wrong type to SIMD splat", sink: &sink)
            }
            try consumer.onSIMDOp(
                extOp: extOp,
                stackDelta: 0,
                imm1: 0,
                imm3: 0,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )
            expressionStack.push(WasmTypedExpr(type: .v128))

        case .shift:
            guard isReachable else { return }
            let shift = try popExpr("shift i32")
            let vector = try popExpr("shift vector")
            guard vector.type.isV128 else {
                throw validationFail("Shift vector must be v128", sink: &sink)
            }
            guard shift.type.isI32 else {
                throw validationFail("Shift amount must be i32", sink: &sink)
            }
            try consumer.onSIMDOp(
                extOp: extOp,
                stackDelta: -1,
                imm1: 0,
                imm3: 0,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )
            expressionStack.push(WasmTypedExpr(type: .v128))

        case .extmul:
            guard isReachable else { return }
            let rhs = try popExpr("rhs")
            let lhs = try popExpr("lhs")
            guard lhs.type.isV128 else {
                throw validationFail("extmul lhs vector must be v128", sink: &sink)
            }
            guard rhs.type.isV128 else {
                throw validationFail("extmul rhs vector must be v128", sink: &sink)
            }
            try consumer.onSIMDOp(
                extOp: extOp,
                stackDelta: -1,
                imm1: 0,
                imm3: 0,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )
            expressionStack.push(WasmTypedExpr(type: .v128))

        case .load(let maxAlignment):
            let (offset, memoryIndex) = try parseSIMDMemoryOp(maxAlignment: maxAlignment, isReachable: isReachable, sink: &sink)
            guard isReachable else { return }
            try consumer.onSIMDOp(
                extOp: extOp,
                stackDelta: 0,
                imm1: offset,
                imm3: UInt64(memoryIndex),
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )
            expressionStack.push(WasmTypedExpr(type: .v128))

        case .loadSplat(let maxAlignment):
            let (offset, memoryIndex) = try parseSIMDMemoryOp(maxAlignment: maxAlignment, isReachable: isReachable, sink: &sink)
            guard isReachable else { return }
            try consumer.onSIMDOp(
                extOp: extOp,
                stackDelta: 0,
                imm1: offset,
                imm3: UInt64(memoryIndex),
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )
            expressionStack.push(WasmTypedExpr(type: .v128))

        case .store:
            if isReachable {
                let value = try popExpr("val")
                guard value.type.isV128 else {
                    throw validationFail("store vector must be v128", sink: &sink)
                }
            }
            let (offset, memoryIndex) = try parseSIMDMemoryOp(maxAlignment: 4, isReachable: isReachable, sink: &sink)
            guard isReachable else { return }
            try consumer.onSIMDOp(
                extOp: extOp,
                stackDelta: -2,
                imm1: offset,
                imm3: UInt64(memoryIndex),
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )

        case .loadLane(let maxAlignment, let laneCount):
            if isReachable {
                let vector = try popExpr("vector")
                guard vector.type.isV128 else {
                    throw validationFail("load_lane input must be a vector", sink: &sink)
                }
            }
            let (offset, memoryIndex) = try parseSIMDMemoryOp(maxAlignment: maxAlignment, isReachable: isReachable, sink: &sink)
            let laneIndex = try parseImmLaneIdx(laneCount)
            guard isReachable else { return }
            let packedImm3 = UInt64(memoryIndex) | (UInt64(laneIndex) &<< 8)
            try consumer.onSIMDOp(
                extOp: extOp,
                stackDelta: -1,
                imm1: offset,
                imm3: packedImm3,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )
            expressionStack.push(WasmTypedExpr(type: .v128))

        case .storeLane(let maxAlignment, let laneCount):
            if isReachable {
                let vector = try popExpr("vector")
                guard vector.type.isV128 else {
                    throw validationFail("store_lane input must be a vector", sink: &sink)
                }
            }
            let (offset, memoryIndex) = try parseSIMDMemoryOp(maxAlignment: maxAlignment, isReachable: isReachable, sink: &sink)
            let laneIndex = try parseImmLaneIdx(laneCount)
            guard isReachable else { return }
            let packedImm3 = UInt64(memoryIndex) | (UInt64(laneIndex) &<< 8)
            try consumer.onSIMDOp(
                extOp: extOp,
                stackDelta: -2,
                imm1: offset,
                imm3: packedImm3,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )

        case .loadExtend:
            let (offset, memoryIndex) = try parseSIMDMemoryOp(maxAlignment: 3, isReachable: isReachable, sink: &sink)
            guard isReachable else { return }
            try consumer.onSIMDOp(
                extOp: extOp,
                stackDelta: 0,
                imm1: offset,
                imm3: UInt64(memoryIndex),
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )
            expressionStack.push(WasmTypedExpr(type: .v128))

        case .loadPad(let maxAlignment):
            let (offset, memoryIndex) = try parseSIMDMemoryOp(maxAlignment: maxAlignment, isReachable: isReachable, sink: &sink)
            guard isReachable else { return }
            try consumer.onSIMDOp(
                extOp: extOp,
                stackDelta: 0,
                imm1: offset,
                imm3: UInt64(memoryIndex),
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )
            expressionStack.push(WasmTypedExpr(type: .v128))

        case .shuffle:
            guard let (low, high) = reader.parseImmByteArray16() else {
                throw fail("can't parse 128-bit shuffle immediate")
            }
            // Every lane index in i8x16.shuffle must be < 32 (2 * 16).
            // Check all 16 bytes for any bit in 0xE0 (>= 32).
            if ((low | high) & 0xE0E0_E0E0_E0E0_E0E0) != 0 {
                throw fail("")
            }
            guard isReachable else { return }
            let b = try popExpr("vector argument")
            guard b.type.isV128 else {
                throw validationFail("shuffle input must be a vector", sink: &sink)
            }
            let a = try popExpr("vector argument")
            guard a.type.isV128 else {
                throw validationFail("shuffle input must be a vector", sink: &sink)
            }
            try consumer.onSIMDShuffle(
                extOp: extOp,
                low: low,
                high: high,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )
            expressionStack.push(WasmTypedExpr(type: .v128))

        case .extractLane:
            let laneIndex = try parseImmLaneIdx(decoded.lane.elementCount)
            guard isReachable else { return }
            let v = try popExpr("vector argument")
            guard v.type.isV128 else {
                throw validationFail("type mismatch for argument 0", sink: &sink)
            }
            let packedImm3 = UInt64(laneIndex) &<< 8
            try consumer.onSIMDOp(
                extOp: extOp,
                stackDelta: 0,
                imm1: 0,
                imm3: packedImm3,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )
            expressionStack.push(WasmTypedExpr(type: decoded.lane.scalarType))

        case .replaceLane:
            let laneIndex = try parseImmLaneIdx(decoded.lane.elementCount)
            guard isReachable else { return }
            let scalar = try popExpr("scalar argument")
            let v = try popExpr("vector argument")
            guard v.type.isV128 else {
                throw validationFail("type mismatch for argument 1", sink: &sink)
            }
            guard scalar.type == decoded.lane.scalarType else {
                throw validationFail("type mismatch for argument 0", sink: &sink)
            }
            let packedImm3 = UInt64(laneIndex) &<< 8
            try consumer.onSIMDOp(
                extOp: extOp,
                stackDelta: -1,
                imm1: 0,
                imm3: packedImm3,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )
            expressionStack.push(WasmTypedExpr(type: .v128))

        case .iFromV:
            guard isReachable else { return }
            let v = try popExpr("vector argument")
            guard v.type.isV128 else {
                throw validationFail("type mismatch for argument 0", sink: &sink)
            }
            try consumer.onSIMDOp(
                extOp: extOp,
                stackDelta: 0,
                imm1: 0,
                imm3: 0,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )
            expressionStack.push(WasmTypedExpr(type: .i32))

        case .vFromV:
            guard isReachable else { return }
            let v = try popExpr("vector argument")
            guard v.type.isV128 else {
                throw validationFail("type mismatch for argument 0", sink: &sink)
            }
            try consumer.onSIMDOp(
                extOp: extOp,
                stackDelta: 0,
                imm1: 0,
                imm3: 0,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )
            expressionStack.push(WasmTypedExpr(type: .v128))

        case .bitwiseSelect:
            guard isReachable else { return }
            let c = try popExpr("vector argument")
            let v2 = try popExpr("vector argument")
            let v1 = try popExpr("vector argument")
            guard v1.type.isV128 else {
                throw validationFail("type mismatch for argument 2", sink: &sink)
            }
            guard v2.type.isV128 else {
                throw validationFail("type mismatch for argument 1", sink: &sink)
            }
            guard c.type.isV128 else {
                throw validationFail("type mismatch for argument 0", sink: &sink)
            }
            try consumer.onSIMDOp(
                extOp: extOp,
                stackDelta: -2,
                imm1: 0,
                imm3: 0,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )
            expressionStack.push(WasmTypedExpr(type: .v128))

        case .relOp:
            guard isReachable else { return }
            let rhs = try popExpr("vector argument")
            let lhs = try popExpr("vector argument")
            guard lhs.type.isV128 else {
                throw validationFail("type mismatch for argument 1", sink: &sink)
            }
            guard rhs.type.isV128 else {
                throw validationFail("type mismatch for argument 0", sink: &sink)
            }
            try consumer.onSIMDOp(
                extOp: extOp,
                stackDelta: -1,
                imm1: 0,
                imm3: 0,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )
            expressionStack.push(WasmTypedExpr(type: .v128))

        case .vFromVV:
            guard isReachable else { return }
            let b = try popExpr("vector argument")
            let a = try popExpr("vector argument")
            guard a.type.isV128 else {
                throw validationFail("type mismatch for argument 1", sink: &sink)
            }
            guard b.type.isV128 else {
                throw validationFail("type mismatch for argument 0", sink: &sink)
            }
            try consumer.onSIMDOp(
                extOp: extOp,
                stackDelta: -1,
                imm1: 0,
                imm3: 0,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )
            expressionStack.push(WasmTypedExpr(type: .v128))

        case .relaxedFMA:
            guard isReachable else { return }
            let c = try popExpr("vector argument")
            let b = try popExpr("vector argument")
            let a = try popExpr("vector argument")
            guard a.type.isV128 else {
                throw validationFail("type mismatch for argument 0", sink: &sink)
            }
            guard b.type.isV128 else {
                throw validationFail("type mismatch for argument 1", sink: &sink)
            }
            guard c.type.isV128 else {
                throw validationFail("type mismatch for argument 2", sink: &sink)
            }
            try consumer.onSIMDOp(
                extOp: extOp,
                stackDelta: -2,
                imm1: 0,
                imm3: 0,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )
            expressionStack.push(WasmTypedExpr(type: .v128))
        }
    }

    @inline(always)
    private mutating func parseSIMDMemoryOp(
        maxAlignment: UInt32,
        isReachable: Bool,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) -> (offset: UInt64, memoryIndex: UInt8) {
        guard contextInfo.memoryCount > 0 else {
            throw validationFail("simd memory instructions need a memory defined in the module", sink: &sink)
        }

        guard var alignment = reader.parseVarUInt32() else {
            throw fail("can't get simd memory op alignment")
        }
        let memoryIndex = try parseMemoryIndexAndFixupAlignment(&alignment, sink: &sink)
        let offset = try parseMemoryOffset(memoryIndex: memoryIndex, sink: &sink)

        guard alignment <= maxAlignment else {
            throw validationFail(
                "alignment: \(alignment) can't be larger than max alignment for simd operation: \(maxAlignment)",
                sink: &sink
            )
        }

        if isReachable {
            let pointer = try popExpr("simd memory op pointer")
            let expectedAddrKind = memoryIs64(memoryIndex, sink: &sink) ? WasmTypeKind.i64.rawValue : WasmTypeKind.i32.rawValue
            guard pointer.type.kind == expectedAddrKind else {
                throw validationFail("pointer type mismatch", sink: &sink)
            }
        }

        return (offset, memoryIndex)
    }

    @inline(always)
    private static func matchesSIMDSplatType(_ type: WasmTypeInfo, lane: WasmSIMDLaneKind) -> Bool {
        switch lane {
        case .i8x16, .i16x8, .i32x4:
            return type.isI32
        case .i64x2:
            return type.isI64
        case .f32x4:
            return type.isF32
        case .f64x2:
            return type.isF64
        case .v128:
            return false
        }
    }

    // MARK: - Atomics (0xFE)

    mutating func parseAtomicExpression(
        isReachable: Bool = true,
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        guard let extOp = reader.parseVarUInt32() else {
            throw fail("can't parse atomic extended opcode")
        }
        currentExtOp = extOp

        guard let decoded = Self.decodeAtomicOp(extOp) else {
            throw fail("invalid extended atomic op \(extOp)")
        }

        if dumpOpcodeStatistics {
            sink.incrementAtomicOpcodeCount(extOp)
        }

        switch decoded {
        case .fence:
            try parseAtomicFence(extOp: extOp, isReachable: isReachable, consumer: &consumer)
        case .load(let memoryType):
            try parseAtomicLoad(extOp: extOp, memoryType: memoryType, isReachable: isReachable, consumer: &consumer, sink: &sink)
        case .store(let memoryType):
            try parseAtomicStore(extOp: extOp, memoryType: memoryType, isReachable: isReachable, consumer: &consumer, sink: &sink)
        case .binaryRMW(let memoryType):
            try parseAtomicBinaryRMW(extOp: extOp, memoryType: memoryType, isReachable: isReachable, consumer: &consumer, sink: &sink)
        case .cmpxchg(let memoryType):
            try parseAtomicCompareExchange(extOp: extOp, memoryType: memoryType, isReachable: isReachable, consumer: &consumer, sink: &sink)
        case .wait(let memoryType):
            try parseAtomicWait(extOp: extOp, memoryType: memoryType, isReachable: isReachable, consumer: &consumer, sink: &sink)
        case .notify:
            try parseAtomicNotify(extOp: extOp, isReachable: isReachable, consumer: &consumer, sink: &sink)
        }
    }

    private mutating func parseAtomicLoad(
        extOp: UInt32,
        memoryType: WasmTypeInfo,
        isReachable: Bool,
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let (offset, memoryIndex) = try parseAtomicMemoryImmediates(extOp: extOp, alignmentError: "can't get load alignment", sink: &sink)
        guard isReachable else { return }

        let pointer = try popExpr("load pointer")
        let expectedAddrKind = memoryIs64(memoryIndex, sink: &sink) ? WasmTypeKind.i64.rawValue : WasmTypeKind.i32.rawValue
        guard pointer.type.kind == expectedAddrKind else {
            throw validationFail("\(extOp) pointer type mismatch", sink: &sink)
        }

        try consumer.onAtomicLoad(
            extOp: extOp,
            offset: offset,
            memoryIndex: memoryIndex,
            startOffset: currentOpcodeStartingOffset,
            endOffset: reader.offset
        )
        expressionStack.push(WasmTypedExpr(type: memoryType))
    }

    private mutating func parseAtomicStore(
        extOp: UInt32,
        memoryType: WasmTypeInfo,
        isReachable: Bool,
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let alignmentError = isReachable ? "can't get store alignment" : "can't get load alignment"
        let (offset, memoryIndex) = try parseAtomicMemoryImmediates(extOp: extOp, alignmentError: alignmentError, sink: &sink)
        guard isReachable else { return }

        let value = try popExpr("store value")
        let pointer = try popExpr("store pointer")

        // Diagnostic text names the prefix opcode ("ExtAtomic") rather than the sub-opcode number.
        let expectedAddrKind = memoryIs64(memoryIndex, sink: &sink) ? WasmTypeKind.i64.rawValue : WasmTypeKind.i32.rawValue
        guard pointer.type.kind == expectedAddrKind else {
            throw validationFail("ExtAtomic pointer type mismatch", sink: &sink)
        }
        guard value.type == memoryType else {
            throw validationFail("ExtAtomic value type mismatch", sink: &sink)
        }

        try consumer.onAtomicStore(
            extOp: extOp,
            offset: offset,
            memoryIndex: memoryIndex,
            startOffset: currentOpcodeStartingOffset,
            endOffset: reader.offset
        )
    }

    private mutating func parseAtomicBinaryRMW(
        extOp: UInt32,
        memoryType: WasmTypeInfo,
        isReachable: Bool,
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let (offset, memoryIndex) = try parseAtomicMemoryImmediates(extOp: extOp, alignmentError: "can't get load alignment", sink: &sink)
        guard isReachable else { return }

        let value = try popExpr("value")
        let pointer = try popExpr("pointer")

        let expectedAddrKind = memoryIs64(memoryIndex, sink: &sink) ? WasmTypeKind.i64.rawValue : WasmTypeKind.i32.rawValue
        guard pointer.type.kind == expectedAddrKind else {
            throw validationFail("\(extOp) pointer type mismatch", sink: &sink)
        }
        guard value.type == memoryType else {
            throw validationFail("\(extOp) value type mismatch", sink: &sink)
        }

        try consumer.onAtomicBinaryRMW(
            extOp: extOp,
            offset: offset,
            memoryIndex: memoryIndex,
            startOffset: currentOpcodeStartingOffset,
            endOffset: reader.offset
        )
        expressionStack.push(WasmTypedExpr(type: memoryType))
    }

    private mutating func parseAtomicCompareExchange(
        extOp: UInt32,
        memoryType: WasmTypeInfo,
        isReachable: Bool,
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let (offset, memoryIndex) = try parseAtomicMemoryImmediates(extOp: extOp, alignmentError: "can't get load alignment", sink: &sink)
        guard isReachable else { return }

        let value = try popExpr("value")
        let expected = try popExpr("expected")
        let pointer = try popExpr("pointer")

        let expectedAddrKind = memoryIs64(memoryIndex, sink: &sink) ? WasmTypeKind.i64.rawValue : WasmTypeKind.i32.rawValue
        guard pointer.type.kind == expectedAddrKind else {
            throw validationFail("\(extOp) pointer type mismatch", sink: &sink)
        }
        guard expected.type == memoryType else {
            throw validationFail("\(extOp) expected type mismatch", sink: &sink)
        }
        guard value.type == memoryType else {
            throw validationFail("\(extOp) value type mismatch", sink: &sink)
        }

        try consumer.onAtomicCompareExchange(
            extOp: extOp,
            offset: offset,
            memoryIndex: memoryIndex,
            startOffset: currentOpcodeStartingOffset,
            endOffset: reader.offset
        )
        expressionStack.push(WasmTypedExpr(type: memoryType))
    }

    private mutating func parseAtomicWait(
        extOp: UInt32,
        memoryType: WasmTypeInfo,
        isReachable: Bool,
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let (offset, memoryIndex) = try parseAtomicMemoryImmediates(extOp: extOp, alignmentError: "can't get load alignment", sink: &sink)
        guard isReachable else { return }

        let timeout = try popExpr("timeout")
        let value = try popExpr("value")
        let pointer = try popExpr("pointer")

        let expectedAddrKind = memoryIs64(memoryIndex, sink: &sink) ? WasmTypeKind.i64.rawValue : WasmTypeKind.i32.rawValue
        guard pointer.type.kind == expectedAddrKind else {
            throw validationFail("\(extOp) pointer type mismatch", sink: &sink)
        }
        guard value.type == memoryType else {
            throw validationFail("\(extOp) value type mismatch", sink: &sink)
        }
        guard timeout.type.isI64 else {
            throw validationFail("\(extOp) timeout type mismatch", sink: &sink)
        }

        try consumer.onAtomicWait(
            extOp: extOp,
            offset: offset,
            memoryIndex: memoryIndex,
            startOffset: currentOpcodeStartingOffset,
            endOffset: reader.offset
        )
        expressionStack.push(WasmTypedExpr(type: .i32))
    }

    private mutating func parseAtomicNotify(
        extOp: UInt32,
        isReachable: Bool,
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let (offset, memoryIndex) = try parseAtomicMemoryImmediates(extOp: extOp, alignmentError: "can't get load alignment", sink: &sink)
        guard isReachable else { return }

        let count = try popExpr("count")
        let pointer = try popExpr("pointer")

        let expectedAddrKind = memoryIs64(memoryIndex, sink: &sink) ? WasmTypeKind.i64.rawValue : WasmTypeKind.i32.rawValue
        guard pointer.type.kind == expectedAddrKind else {
            throw validationFail("\(extOp) pointer type mismatch", sink: &sink)
        }
        guard count.type.isI32 else {
            throw validationFail("\(extOp) count type mismatch", sink: &sink)
        }

        try consumer.onAtomicNotify(
            extOp: extOp,
            offset: offset,
            memoryIndex: memoryIndex,
            startOffset: currentOpcodeStartingOffset,
            endOffset: reader.offset
        )
        expressionStack.push(WasmTypedExpr(type: .i32))
    }

    private mutating func parseAtomicFence(
        extOp: UInt32,
        isReachable: Bool,
        consumer: inout Consumer
    ) throws(WasmFunctionParseError) {
        guard let flags = reader.parseUInt8() else {
            throw fail("can't get flags")
        }
        guard flags == 0x0 else {
            throw fail("flags should be 0x0 but got \(flags)")
        }
        guard isReachable else { return }
        try consumer.onAtomicFence(extOp: extOp, flags: flags, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
    }

    @inline(always)
    private mutating func parseAtomicMemoryImmediates(
        extOp: UInt32,
        alignmentError: Swift.String,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) -> (offset: UInt64, memoryIndex: UInt8) {
        guard contextInfo.memoryCount > 0 else {
            throw validationFail("atomic instruction without memory", sink: &sink)
        }

        guard var alignment = reader.parseVarUInt32() else {
            throw fail(alignmentError)
        }
        let memoryIndex = try parseMemoryIndexAndFixupAlignment(&alignment, sink: &sink)

        let naturalAlignment = Self.atomicMemoryLog2Alignment(extOp)
        if alignment != naturalAlignment {
            // alignment is masked to 0...63 by parseMemoryIndexAndFixupAlignment and naturalAlignment is 0...3.
            let actualBytes = UInt64(1) &<< alignment
            let expectedBytes = UInt64(1) &<< naturalAlignment
            throw fail("byte alignment \(actualBytes) does not match against atomic op's natural alignment \(expectedBytes)")
        }

        let offset = try parseMemoryOffset(memoryIndex: memoryIndex, sink: &sink)
        return (offset, memoryIndex)
    }

    @inline(always)
    private static func atomicMemoryLog2Alignment(_ extOp: UInt32) -> UInt32 {
        switch extOp {
        case 0x12, 0x14, 0x19, 0x1b,
            0x20, 0x22, 0x27, 0x29, 0x2e, 0x30,
            0x35, 0x37, 0x3c, 0x3e, 0x43, 0x45,
            0x4a, 0x4c:
            return 0
        case 0x13, 0x15, 0x1a, 0x1c,
            0x21, 0x23, 0x28, 0x2a, 0x2f, 0x31,
            0x36, 0x38, 0x3d, 0x3f, 0x44, 0x46,
            0x4b, 0x4d:
            return 1
        case 0x00, 0x01,
            0x10, 0x16, 0x17, 0x1d,
            0x1e, 0x24, 0x25, 0x2b, 0x2c, 0x32,
            0x33, 0x39, 0x3a, 0x40, 0x41, 0x47,
            0x48, 0x4e:
            return 2
        case 0x02,
            0x11, 0x18, 0x1f, 0x26, 0x2d, 0x34, 0x3b, 0x42, 0x49:
            return 3
        default:
            return 0
        }
    }

    // MARK: - SIMD & Atomic Opcode Tables

    private enum WasmSIMDLaneKind {
        case v128
        case i8x16
        case i16x8
        case i32x4
        case i64x2
        case f32x4
        case f64x2

        @inline(always)
        var elementCount: UInt8 {
            switch self {
            case .i8x16: 16
            case .i16x8: 8
            case .i32x4, .f32x4: 4
            case .i64x2, .f64x2: 2
            case .v128: 1
            }
        }

        @inline(always)
        var scalarType: WasmTypeInfo {
            switch self {
            case .i8x16, .i16x8, .i32x4: .i32
            case .i64x2: .i64
            case .f32x4: .f32
            case .f64x2: .f64
            case .v128: .v128
            }
        }
    }

    private enum SIMDOpShape {
        case const
        case splat
        case shift
        case extmul
        case load(maxAlignment: UInt32)
        case loadSplat(maxAlignment: UInt32)
        case store
        case loadLane(maxAlignment: UInt32, laneCount: UInt8)
        case storeLane(maxAlignment: UInt32, laneCount: UInt8)
        case loadExtend
        case loadPad(maxAlignment: UInt32)
        case shuffle
        case extractLane
        case replaceLane
        case iFromV
        case vFromV
        case bitwiseSelect
        case relOp
        case vFromVV
        case relaxedFMA
    }

    private struct SIMDOpDescriptor {
        let shape: SIMDOpShape
        let lane: WasmSIMDLaneKind
        let isRelaxed: Bool

        @inline(always)
        init(_ shape: SIMDOpShape, _ lane: WasmSIMDLaneKind = .v128, relaxed: Bool = false) {
            self.shape = shape
            self.lane = lane
            self.isRelaxed = relaxed
        }
    }

    private enum AtomicOpDescriptor {
        case fence
        case load(WasmTypeInfo)
        case store(WasmTypeInfo)
        case binaryRMW(WasmTypeInfo)
        case cmpxchg(WasmTypeInfo)
        case wait(WasmTypeInfo)
        case notify
    }

    @inline(always)
    private static func decodePackedSIMD(_ packed: UInt16) -> SIMDOpDescriptor {
        let lane: WasmSIMDLaneKind
        switch (packed &>> 5) & 0x7 {
        case 1: lane = .i8x16
        case 2: lane = .i16x8
        case 3: lane = .i32x4
        case 4: lane = .i64x2
        case 5: lane = .f32x4
        case 6: lane = .f64x2
        default: lane = .v128
        }
        let param = UInt32((packed &>> 8) & 0x7)
        let relaxed = (packed & 0x0800) != 0
        let shape: SIMDOpShape
        switch packed & 0x1F {
        case 1: shape = .const
        case 2: shape = .splat
        case 3: shape = .shift
        case 4: shape = .extmul
        case 5: shape = .load(maxAlignment: param)
        case 6: shape = .loadSplat(maxAlignment: param)
        case 7: shape = .store
        case 8: shape = .loadLane(maxAlignment: param, laneCount: UInt8(16 &>> param))
        case 9: shape = .storeLane(maxAlignment: param, laneCount: UInt8(16 &>> param))
        case 10: shape = .loadExtend
        case 11: shape = .loadPad(maxAlignment: param)
        case 12: shape = .shuffle
        case 13: shape = .extractLane
        case 14: shape = .replaceLane
        case 15: shape = .iFromV
        case 16: shape = .vFromV
        case 17: shape = .bitwiseSelect
        case 18: shape = .relOp
        case 19: shape = .vFromVV
        default: shape = .relaxedFMA
        }
        return SIMDOpDescriptor(shape, lane, relaxed: relaxed)
    }

    @inline(always)
    private static func decodeAtomicOp(_ extOp: UInt32) -> AtomicOpDescriptor? {
        switch extOp {
        case 0x00: return .notify
        case 0x01: return .wait(.i32)
        case 0x02: return .wait(.i64)
        case 0x03: return .fence

        // Atomic loads
        case 0x10, 0x12, 0x13: return .load(.i32)
        case 0x11, 0x14, 0x15, 0x16: return .load(.i64)

        // Atomic stores
        case 0x17, 0x19, 0x1a: return .store(.i32)
        case 0x18, 0x1b, 0x1c, 0x1d: return .store(.i64)

        // Atomic binary RMW (add, sub, and, or, xor, xchg)
        case 0x1e, 0x20, 0x21,
            0x25, 0x27, 0x28,
            0x2c, 0x2e, 0x2f,
            0x33, 0x35, 0x36,
            0x3a, 0x3c, 0x3d,
            0x41, 0x43, 0x44:
            return .binaryRMW(.i32)
        case 0x1f, 0x22, 0x23, 0x24,
            0x26, 0x29, 0x2a, 0x2b,
            0x2d, 0x30, 0x31, 0x32,
            0x34, 0x37, 0x38, 0x39,
            0x3b, 0x3e, 0x3f, 0x40,
            0x42, 0x45, 0x46, 0x47:
            return .binaryRMW(.i64)

        // Atomic cmpxchg
        case 0x48, 0x4a, 0x4b: return .cmpxchg(.i32)
        case 0x49, 0x4c, 0x4d, 0x4e: return .cmpxchg(.i64)

        default:
            return nil
        }
    }
}

#endif // _pointerBitWidth(_64)
