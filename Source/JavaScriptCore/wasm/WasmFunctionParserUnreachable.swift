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

// Unreachable-code decoding and validation for WebAssembly function bodies.

#if _pointerBitWidth(_64)

internal import JSCSwiftBoundary

extension WasmFunctionParser where Consumer: ~Copyable {
    // MARK: - Unreachable Expression Dispatcher

    @inline(always)
    private mutating func emitUnreachableNoOp(isExtended: Bool = false, consumer: inout Consumer) throws(WasmFunctionParseError) {
        try consumer.onUnreachableNoOp(
            opcode: currentOpcode,
            extOpcode: isExtended ? currentExtOp : 0,
            isExtended: isExtended,
            unreachableBlocks: unreachableBlocks,
            startOffset: currentOpcodeStartingOffset,
            endOffset: reader.offset
        )
    }

    // FIXME: We should try to use the same decoder function for both unreachable and reachable code. https://bugs.webkit.org/show_bug.cgi?id=165965
    mutating func parseUnreachableExpression(
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        assert(unreachableBlocks > 0)

        switch currentOpcode {
        // MARK: Control Flow Exiting or Adjusting Unreachable Depth

        case WasmOpcode.else:
            if unreachableBlocks > 1 {
                try emitUnreachableNoOp(consumer: &consumer)
                return
            }

            // controlStack is non-empty while inside parseBody's loop.
            let topIndex = controlStack.count &- 1
            let data = controlStack.readAt(topIndex)
            unreachableBlocks = 0
            if !data.isIf {
                throw validationFail("else block isn't associated to an if", sink: &sink)
            }

            try consumer.onElseToUnreachable(startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
            controlStack.withEntry(at: topIndex) {
                $0.blockKind = .else
                $0.elseSaveCount = 0
            }
            expressionStack.removeSubrange(currentStackBegin..<expressionStack.count)
            restoreElseSave(data)
            resetLocalInitStackToHeight(data.localInitStackHeight)
            return

        case WasmOpcode.catch:
            let exceptionIndex = try parseExceptionIndex(sink: &sink)

            if unreachableBlocks > 1 {
                try emitUnreachableNoOp(consumer: &consumer)
                return
            }

            // controlStack is non-empty while inside parseBody's loop.
            let topIndex = controlStack.count &- 1
            let data = controlStack.readAt(topIndex)
            if !data.isTryOrCatch {
                throw validationFail("catch block isn't associated to a try", sink: &sink)
            }

            let exnSigIdx = sink.exceptionTypeSignatureIndex(exceptionIndex)
            let argumentCount = sink.rttArgumentCount(exnSigIdx)
            var i: UInt32 = 0
            while i < argumentCount {
                let argumentType = sink.rttArgumentType(exnSigIdx, i)
                if argumentType.isV128 {
                    try notifyUsesSIMD(consumer: &consumer)
                }
                i &+= 1
            }

            unreachableBlocks = 0
            expressionStack.removeSubrange(currentStackBegin..<expressionStack.count)
            try consumer.onCatchToUnreachable(
                exceptionIndex: exceptionIndex,
                exceptionArgumentCount: argumentCount,
                startOffset: currentOpcodeStartingOffset,
                endOffset: reader.offset
            )
            controlStack.withEntry(at: topIndex) { $0.blockKind = .catch }

            expressionStack.reserveCapacity(expressionStack.count &+ Int(argumentCount))
            i = 0
            while i < argumentCount {
                let argumentType = sink.rttArgumentType(exnSigIdx, i)
                expressionStack.push(WasmTypedExpr(type: argumentType))
                i &+= 1
            }

            resetLocalInitStackToHeight(data.localInitStackHeight)
            return

        case WasmOpcode.catchAll:
            if unreachableBlocks > 1 {
                try emitUnreachableNoOp(consumer: &consumer)
                return
            }

            // controlStack is non-empty while inside parseBody's loop.
            let topIndex = controlStack.count &- 1
            let data = controlStack.readAt(topIndex)
            unreachableBlocks = 0
            expressionStack.removeSubrange(currentStackBegin..<expressionStack.count)
            if !data.isTryOrCatch {
                throw validationFail("catch block isn't associated to a try", sink: &sink)
            }

            try consumer.onCatchAllToUnreachable(startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
            controlStack.withEntry(at: topIndex) { $0.blockKind = .catchAll }
            resetLocalInitStackToHeight(data.localInitStackHeight)
            return

        case WasmOpcode.delegate:
            if controlStack.count == 1 {
                throw fail("can't use delegate at the top-level of a function")
            }

            let target = try parseDelegateTarget(unreachableBlocks: unreachableBlocks)

            if unreachableBlocks == 1 {
                let controlEntry = controlStack.removeLast()
                if !controlEntry.isTry {
                    throw validationFail("delegate isn't associated to a try", sink: &sink)
                }

                // parseDelegateTarget validated target < controlStack.count (after pop).
                let targetIndex = controlStack.count &- 1 &- Int(target)
                let targetData = controlStack.readAt(targetIndex)
                if !targetData.isTry && !targetData.isTopLevel {
                    throw validationFail("delegate target isn't a try block", sink: &sink)
                }

                try consumer.onDelegateToUnreachable(
                    targetDepth: target,
                    startOffset: currentOpcodeStartingOffset,
                    endOffset: reader.offset,
                    nextByte: reader.peekUInt8()
                )

                // Drop child's slice and pre-allocate result placeholder slots that the generator will fill in.
                expressionStack.removeSubrange(currentStackBegin..<expressionStack.count)
                let sig = controlEntry.signature
                expressionStack.reserveCapacity(expressionStack.count &+ Int(sig.returnCount))
                var i: UInt32 = 0
                while i < sig.returnCount {
                    expressionStack.push(WasmTypedExpr(type: sig.returnType(i, sink: &sink)))
                    i &+= 1
                }

                currentStackBegin = parentEntryBegin()
                resetLocalInitStackToHeight(controlEntry.localInitStackHeight)
                unreachableBlocks = 0
                return
            }

            // unreachableBlocks > 1 is an invariant here.
            unreachableBlocks &-= 1
            try emitUnreachableNoOp(consumer: &consumer)
            return

        case WasmOpcode.end:
            if unreachableBlocks == 1 {
                let data = controlStack.removeLast()
                let parentBegin = parentEntryBegin()
                if data.isIf {
                    expressionStack.removeSubrange(currentStackBegin..<expressionStack.count)
                    restoreElseSave(data)
                    try checkResultsAndWiden(data.signature, sink: &sink)
                } else {
                    expressionStack.removeSubrange(currentStackBegin..<expressionStack.count)
                    let sig = data.signature
                    expressionStack.reserveCapacity(expressionStack.count &+ Int(sig.returnCount))
                    var i: UInt32 = 0
                    while i < sig.returnCount {
                        expressionStack.push(WasmTypedExpr(type: sig.returnType(i, sink: &sink)))
                        i &+= 1
                    }
                }

                try consumer.onEndToUnreachable(
                    startOffset: currentOpcodeStartingOffset,
                    endOffset: reader.offset,
                    nextByte: reader.peekUInt8()
                )
                currentStackBegin = parentBegin
                if !data.isTopLevel {
                    resetLocalInitStackToHeight(data.localInitStackHeight)
                }
                unreachableBlocks = 0
                return
            }

            // unreachableBlocks > 1 is an invariant here.
            unreachableBlocks &-= 1
            try emitUnreachableNoOp(consumer: &consumer)
            return

        case WasmOpcode.try, WasmOpcode.loop, WasmOpcode.if, WasmOpcode.block:
            // Bounded by function body byte count (<= maxFunctionSize), well below UInt32.max.
            unreachableBlocks &+= 1
            do {
                _ = try parseBlockSignatureAndNotifySIMD(consumer: &consumer, sink: &sink)
            } catch {
                throw fail("can't get inline type for \(formatOpcode(currentOpcode, sink: &sink)) in unreachable context")
            }
            try emitUnreachableNoOp(consumer: &consumer)
            return

        case WasmOpcode.brTable:
            guard let numberOfTargets = reader.parseVarUInt32() else {
                throw fail("can't get the number of targets for br_table in unreachable context")
            }
            if numberOfTargets == UInt32.max {
                throw fail("br_table's number of targets is too big \(numberOfTargets)")
            }

            var i: UInt32 = 0
            while i < numberOfTargets {
                guard reader.parseVarUInt32() != nil else {
                    throw fail("can't get \(i)th target for br_table in unreachable context")
                }
                i &+= 1
            }

            guard reader.parseVarUInt32() != nil else {
                throw fail("can't get default target for br_table in unreachable context")
            }
            try emitUnreachableNoOp(consumer: &consumer)
            return

        case WasmOpcode.tryTable:
            // Bounded by function body byte count (<= maxFunctionSize), well below UInt32.max.
            unreachableBlocks &+= 1

            do {
                _ = try parseBlockSignatureAndNotifySIMD(consumer: &consumer, sink: &sink)
            } catch {
                throw fail("can't get try_table's signature in unreachable context")
            }

            guard let numberOfCatches = reader.parseVarUInt32() else {
                throw fail("can't get the number of catch statements for try_table in unreachable context")
            }

            var i: UInt32 = 0
            while i < numberOfCatches {
                guard let catchOpcode = reader.parseUInt8() else {
                    throw fail("can't get catch opcode for try_table in unreachable context")
                }
                if catchOpcode > 0x03 {
                    throw fail("invalid catch opcode for try_table in unreachable context")
                }
                if catchOpcode < 2 {
                    do {
                        _ = try parseExceptionIndex(sink: &sink)
                    } catch {
                        throw fail("invalid exception tag for try_table in unreachable context")
                    }
                }
                guard reader.parseVarUInt32() != nil else {
                    throw fail("invalid destination label for try_table in unreachable context")
                }
                i &+= 1
            }
            try emitUnreachableNoOp(consumer: &consumer)
            return

        // MARK: Calls

        case WasmOpcode.tailCallIndirect:
            if !useWasmTailCalls {
                throw fail("wasm tail calls are not enabled")
            }
            try parseUnreachableCallIndirectImmediates(sink: &sink)
            try emitUnreachableNoOp(consumer: &consumer)
            return

        case WasmOpcode.callIndirect:
            try parseUnreachableCallIndirectImmediates(sink: &sink)
            try emitUnreachableNoOp(consumer: &consumer)
            return

        case WasmOpcode.tailCallRef:
            if !useWasmTailCalls {
                throw fail("wasm tail calls are not enabled")
            }
            guard reader.parseVarUInt32() != nil else {
                throw fail("can't call_ref's signature index in unreachable context")
            }
            try emitUnreachableNoOp(consumer: &consumer)
            return

        case WasmOpcode.callRef:
            guard reader.parseVarUInt32() != nil else {
                throw fail("can't call_ref's signature index in unreachable context")
            }
            try emitUnreachableNoOp(consumer: &consumer)
            return

        case WasmOpcode.tailCall:
            if !useWasmTailCalls {
                throw fail("wasm tail calls are not enabled")
            }
            _ = try parseFunctionIndex()
            try emitUnreachableNoOp(consumer: &consumer)
            return

        case WasmOpcode.call:
            _ = try parseFunctionIndex()
            try emitUnreachableNoOp(consumer: &consumer)
            return

        // MARK: Constants

        case WasmOpcode.f32Const:
            guard reader.parseUInt32() != nil else {
                throw fail("can't parse 32-bit floating-point constant")
            }
            try emitUnreachableNoOp(consumer: &consumer)
            return

        case WasmOpcode.f64Const:
            guard reader.parseUInt64() != nil else {
                throw fail("can't parse 64-bit floating-point constant")
            }
            try emitUnreachableNoOp(consumer: &consumer)
            return

        case WasmOpcode.i32Const:
            guard reader.parseVarInt32() != nil else {
                throw fail("can't get immediate for \(formatOpcode(currentOpcode, sink: &sink)) in unreachable context")
            }
            try emitUnreachableNoOp(consumer: &consumer)
            return

        case WasmOpcode.i64Const:
            guard reader.parseVarInt64() != nil else {
                throw fail("can't get immediate for \(formatOpcode(currentOpcode, sink: &sink)) in unreachable context")
            }
            try emitUnreachableNoOp(consumer: &consumer)
            return

        // MARK: Memory Load & Store (Two-Immediate Ops)

        case 0x28...0x3E:
            if contextInfo.memoryCount == 0 {
                throw fail("load/store instruction without memory")
            }
            guard var alignment = reader.parseVarUInt32() else {
                throw fail("can't get first immediate for \(formatOpcode(currentOpcode, sink: &sink)) in unreachable context")
            }
            let memoryIndex = try parseMemoryIndexAndFixupAlignment(&alignment, sink: &sink)
            let naturalAlignment = WasmOpcode.memoryLog2Alignment(currentOpcode)
            if alignment > naturalAlignment {
                let actualBytes = UInt64(1) &<< alignment
                let naturalBytes = UInt64(1) &<< naturalAlignment
                throw fail(
                    "byte alignment \(actualBytes) exceeds \(formatOpcode(currentOpcode, sink: &sink))'s natural alignment \(naturalBytes)"
                )
            }
            _ = try parseMemoryOffset(memoryIndex: memoryIndex, sink: &sink)
            try emitUnreachableNoOp(consumer: &consumer)
            return

        case WasmOpcode.currentMemory, WasmOpcode.growMemory:
            if contextInfo.memoryCount == 0 {
                throw fail("grow_memory/current_memory is only valid if a memory is defined or imported")
            }
            _ = try parseMemoryIndex(sink: &sink)
            try emitUnreachableNoOp(consumer: &consumer)
            return

        // MARK: Locals, Globals, Tables, Select

        case WasmOpcode.getLocal:
            let index = try parseIndexForLocal(sink: &sink)
            try checkLocalInitialized(index, type: locals.readAt(Int(index)), sink: &sink)
            try emitUnreachableNoOp(consumer: &consumer)
            return

        case WasmOpcode.setLocal, WasmOpcode.teeLocal:
            let index = try parseIndexForLocal(sink: &sink)
            pushLocalInitialized(index, type: locals.readAt(Int(index)))
            try emitUnreachableNoOp(consumer: &consumer)
            return

        case WasmOpcode.getGlobal, WasmOpcode.setGlobal:
            _ = try parseIndexForGlobal(sink: &sink)
            try emitUnreachableNoOp(consumer: &consumer)
            return

        case WasmOpcode.annotatedSelect:
            guard let size = reader.parseVarUInt32() else {
                throw fail("select can't parse the size of annotation vector")
            }
            if size != 1 {
                throw fail("select invalid result arity for")
            }
            guard parseValueType(sink: &sink) != nil else {
                throw fail("select can't parse annotations")
            }
            try emitUnreachableNoOp(consumer: &consumer)
            return

        case WasmOpcode.tableGet, WasmOpcode.tableSet:
            _ = try parseTableIndex(sink: &sink)
            try emitUnreachableNoOp(consumer: &consumer)
            return

        // MARK: Branches & Exceptions

        case WasmOpcode.rethrow:
            // Rethrow validates against reachable control stack depth (unreachableBlocks = 0).
            let target = try parseBranchTarget(unreachableBlocks: 0)
            // parseBranchTarget validated target < controlStack.count.
            let targetIndex = controlStack.count &- 1 &- Int(target)
            if !controlStack.readAt(targetIndex).isAnyCatch {
                throw validationFail("rethrow doesn't refer to a catch block", sink: &sink)
            }
            try emitUnreachableNoOp(consumer: &consumer)
            return

        case WasmOpcode.br, WasmOpcode.brIf, WasmOpcode.brOnNull, WasmOpcode.brOnNonNull:
            _ = try parseBranchTarget(unreachableBlocks: unreachableBlocks)
            try emitUnreachableNoOp(consumer: &consumer)
            return

        case WasmOpcode.throw:
            _ = try parseExceptionIndex(sink: &sink)
            try emitUnreachableNoOp(consumer: &consumer)
            return

        case WasmOpcode.throwRef:
            try emitUnreachableNoOp(consumer: &consumer)
            return

        // MARK: Reference Ops

        case WasmOpcode.refIsNull, WasmOpcode.refAsNonNull, WasmOpcode.refEq:
            try emitUnreachableNoOp(consumer: &consumer)
            return

        case WasmOpcode.refNull:
            guard parseHeapType(sink: &sink) != nil else {
                throw fail("can't get heap type for \(formatOpcode(currentOpcode, sink: &sink)) in unreachable context")
            }
            try emitUnreachableNoOp(consumer: &consumer)
            return

        case WasmOpcode.refFunc:
            let index = try parseFunctionIndex()
            if !sink.functionIsDeclared(index) {
                throw validationFail("ref.func index \(index) isn't declared", sink: &sink)
            }
            try emitUnreachableNoOp(consumer: &consumer)
            return

        // MARK: Extended Prefix Opcodes (0xFC, 0xFB, 0xFE, 0xFD)

        case WasmOpcode.ext1:
            try parseUnreachableExt1(consumer: &consumer, sink: &sink)
            return

        case WasmOpcode.extGC:
            try parseUnreachableExtGC(consumer: &consumer, sink: &sink)
            return

        case WasmOpcode.extAtomic:
            try parseAtomicExpression(isReachable: false, consumer: &consumer, sink: &sink)
            try emitUnreachableNoOp(isExtended: true, consumer: &consumer)
            return

        case WasmOpcode.extSIMD:
            try parseSIMDExpression(isReachable: false, consumer: &consumer, sink: &sink)
            try emitUnreachableNoOp(isExtended: true, consumer: &consumer)
            return

        // MARK: No-Immediate Opcodes

        // All remaining valid opcodes (binary, unary, unreachable, nop, return, select, drop)
        // take no immediates.
        default:
            if !WasmOpcode.isValid(currentOpcode) {
                throw fail("invalid opcode \(currentOpcode)")
            }
            try emitUnreachableNoOp(consumer: &consumer)
            return
        }
    }

    // MARK: - Unreachable Immediate Helpers

    private mutating func parseUnreachableCallIndirectImmediates(sink: inout JSC.Wasm.WasmFunctionSinkFacade) throws(WasmFunctionParseError)
    {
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
        if sink.tableInfo(tableIndex).isFuncref == 0 {
            throw fail("call_indirect is only valid when a table has type funcref")
        }
        if sink.rttKind(signatureIndex) != .Function {
            throw validationFail("invalid type index (not a function signature) for call_indirect, got \(signatureIndex)", sink: &sink)
        }
    }

    private mutating func parseUnreachableStructTypeIndex(
        operation: Swift.String,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) -> UInt32 {
        guard let typeIndex = reader.parseVarUInt32() else {
            throw fail("can't get type index for \(operation)")
        }
        if typeIndex >= contextInfo.typeCount {
            throw validationFail("\(operation) index \(typeIndex) is out of bound", sink: &sink)
        }
        if sink.rttKind(typeIndex) != .Struct {
            throw validationFail("\(operation): invalid type index \(typeIndex)", sink: &sink)
        }
        return typeIndex
    }

    private mutating func parseUnreachableStructFieldIndex(
        operation: Swift.String,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let structTypeIndex = try parseUnreachableStructTypeIndex(operation: operation, sink: &sink)
        guard let fieldIndex = reader.parseVarUInt32() else {
            throw fail("can't get field index for \(operation)")
        }
        if fieldIndex >= sink.rttFieldCount(structTypeIndex) {
            throw fail("\(operation) field immediate \(fieldIndex) is out of bounds")
        }
    }

    @inline(always)
    private func resolveUnreachableRefType(heapType: Int32, isNullable: Bool, sink: inout JSC.Wasm.WasmFunctionSinkFacade) -> WasmTypeInfo {
        let refKind = isNullable ? WasmTypeKind.refNull.rawValue : WasmTypeKind.reference.rawValue
        if heapType < 0 {
            return WasmTypeInfo(abstractRef: refKind, heapKind: Int8(truncatingIfNeeded: heapType))
        }
        return WasmTypeInfo(concreteRef: refKind, rttHandle: sink.rttCanonicalHandle(UInt32(heapType)))
    }

    // MARK: - 0xFC Extended Opcodes (Table / Memory / Trunc-Sat / Wide Arithmetic)

    private mutating func parseUnreachableExt1(
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        guard let extOp = reader.parseVarUInt32() else {
            throw fail("can't parse extended 0xfc opcode")
        }
        currentExtOp = extOp

        switch extOp {
        case WasmExt1Opcode.i32TruncSatF32S...WasmExt1Opcode.i64TruncSatF64U:
            break
        case WasmExt1Opcode.memoryInit:
            _ = try parseDataSegmentIndex(sink: &sink)
            _ = try parseMemoryIndex(sink: &sink)
        case WasmExt1Opcode.dataDrop:
            _ = try parseDataSegmentIndex(sink: &sink)
        case WasmExt1Opcode.memoryCopy:
            _ = try parseMemoryIndex(sink: &sink)
            _ = try parseMemoryIndex(sink: &sink)
        case WasmExt1Opcode.memoryFill:
            _ = try parseMemoryIndex(sink: &sink)
        case WasmExt1Opcode.tableInit:
            _ = try parseElementIndex(sink: &sink)
            _ = try parseTableIndex(sink: &sink)
        case WasmExt1Opcode.elemDrop:
            _ = try parseElementIndex(sink: &sink)
        case WasmExt1Opcode.tableCopy:
            _ = try parseTableIndex(sink: &sink)
            _ = try parseTableIndex(sink: &sink)
        case WasmExt1Opcode.tableGrow, WasmExt1Opcode.tableSize, WasmExt1Opcode.tableFill:
            _ = try parseTableIndex(sink: &sink)
        case WasmExt1Opcode.i64Add128...WasmExt1Opcode.i64MulWideU:
            if !useWasmWideArithmetic {
                throw fail("wasm wide arithmetic is not enabled")
            }
        default:
            throw fail("invalid extended 0xfc op \(extOp)")
        }
        try emitUnreachableNoOp(isExtended: true, consumer: &consumer)
    }

    // MARK: - 0xFB Extended GC Opcodes

    private mutating func parseUnreachableExtGC(
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        guard let extOp = reader.parseVarUInt32() else {
            throw fail("can't parse extended GC opcode")
        }
        currentExtOp = extOp
        if extOp <= 0x1e && dumpOpcodeStatistics {
            sink.incrementGCOpcodeCount(extOp)
        }

        switch extOp {
        case 0:
            _ = try parseUnreachableStructTypeIndex(operation: "struct.new", sink: &sink)
        case 1:
            _ = try parseUnreachableStructTypeIndex(operation: "struct.new_default", sink: &sink)
        case 2:
            try parseUnreachableStructFieldIndex(operation: "struct.get", sink: &sink)
        case 3:
            try parseUnreachableStructFieldIndex(operation: "struct.get_s", sink: &sink)
        case 4:
            try parseUnreachableStructFieldIndex(operation: "struct.get_u", sink: &sink)
        case 5:
            try parseUnreachableStructFieldIndex(operation: "struct.set", sink: &sink)
        case 6:
            guard reader.parseVarUInt32() != nil else {
                throw fail("can't get type index immediate for array.new in unreachable context")
            }
        case 7:
            guard reader.parseVarUInt32() != nil else {
                throw fail("can't get type index immediate for array.new_default in unreachable context")
            }
        case 8:
            guard reader.parseVarUInt32() != nil else {
                throw fail("can't get type index immediate for array.new_fixed in unreachable context")
            }
            guard reader.parseVarUInt32() != nil else {
                throw fail("can't get argument count for array.new_fixed in unreachable context")
            }
        case 9:
            guard reader.parseVarUInt32() != nil else {
                throw fail("can't get type index immediate for array.new_data in unreachable context")
            }
            guard reader.parseVarUInt32() != nil else {
                throw fail("can't get data segment index for array.new_data in unreachable context")
            }
        case 10:
            guard reader.parseVarUInt32() != nil else {
                throw fail("can't get type index immediate for array.new_elem in unreachable context")
            }
            guard reader.parseVarUInt32() != nil else {
                throw fail("can't get elements segment index for array.new_elem in unreachable context")
            }
        case 11:
            guard reader.parseVarUInt32() != nil else {
                throw fail("can't get type index immediate for array.get in unreachable context")
            }
        case 12:
            guard reader.parseVarUInt32() != nil else {
                throw fail("can't get type index immediate for array.get_s in unreachable context")
            }
        case 13:
            guard reader.parseVarUInt32() != nil else {
                throw fail("can't get type index immediate for array.get_u in unreachable context")
            }
        case 14:
            guard reader.parseVarUInt32() != nil else {
                throw fail("can't get type index immediate for array.set in unreachable context")
            }
        case 15:
            break
        case 16:
            guard reader.parseVarUInt32() != nil else {
                throw fail("can't get type index immediate for array.fill in unreachable context")
            }
        case 17:
            guard reader.parseVarUInt32() != nil else {
                throw fail("can't get first type index immediate for array.copy in unreachable context")
            }
            guard reader.parseVarUInt32() != nil else {
                throw fail("can't get second type index immediate for array.copy in unreachable context")
            }
        case 18:
            guard reader.parseVarUInt32() != nil else {
                throw fail("can't get first type index immediate for array.init_data in unreachable context")
            }
            guard reader.parseVarUInt32() != nil else {
                throw fail("can't get second type index immediate for array.init_data in unreachable context")
            }
        case 19:
            guard reader.parseVarUInt32() != nil else {
                throw fail("can't get first type index immediate for array.init_elem in unreachable context")
            }
            guard reader.parseVarUInt32() != nil else {
                throw fail("can't get second type index immediate for array.init_elem in unreachable context")
            }
        case 20, 21, 22, 23:
            let opName = (extOp == 22 || extOp == 23) ? "ref.cast" : "ref.test"
            guard parseHeapType(sink: &sink) != nil else {
                throw fail("can't get heap type for \(opName)")
            }
        case 24, 25:
            let opName = extOp == 24 ? "br_on_cast" : "br_on_cast_fail"
            guard let flags = reader.parseUInt8() else {
                throw validationFail("can't get flags byte for \(opName)", sink: &sink)
            }
            if (flags & 0xFC) != 0 {
                throw validationFail("reserved bits set in flags byte for \(opName)", sink: &sink)
            }
            let hasNull1 = (flags & 0x1) != 0
            let hasNull2 = (flags & 0x2) != 0

            _ = try parseBranchTarget(unreachableBlocks: unreachableBlocks)

            guard let heapType1 = parseHeapType(sink: &sink) else {
                throw fail("can't get first heap type for \(opName)")
            }
            guard let heapType2 = parseHeapType(sink: &sink) else {
                throw fail("can't get second heap type for \(opName)")
            }

            let sourceRefType = resolveUnreachableRefType(heapType: heapType1, isNullable: hasNull1, sink: &sink)
            let targetRefType = resolveUnreachableRefType(heapType: heapType2, isNullable: hasNull2, sink: &sink)
            if !isSubtype(targetRefType, sourceRefType, sink: &sink) {
                throw validationFail("target heaptype was not a subtype of source heaptype for \(opName)", sink: &sink)
            }
        case 26, 27, 28, 29, 30:
            break
        default:
            throw fail("invalid extended GC op \(extOp)")
        }
        try emitUnreachableNoOp(isExtended: true, consumer: &consumer)
    }
}

#endif // _pointerBitWidth(_64)
