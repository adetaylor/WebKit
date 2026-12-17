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

extension WasmFunctionParser where Consumer: ~Copyable {
    // MARK: - GC (0xFB)

    mutating func parseGCExpression(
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
        case 0x00: // struct.new
            try parseStructNew(consumer: &consumer, sink: &sink)
        case 0x01: // struct.new_default
            try parseStructNewDefault(consumer: &consumer, sink: &sink)
        case 0x02, 0x03, 0x04: // struct.get, struct.get_s, struct.get_u
            try parseStructGet(extOp: extOp, consumer: &consumer, sink: &sink)
        case 0x05: // struct.set
            try parseStructSet(consumer: &consumer, sink: &sink)
        case 0x06: // array.new
            try parseArrayNew(consumer: &consumer, sink: &sink)
        case 0x07: // array.new_default
            try parseArrayNewDefault(consumer: &consumer, sink: &sink)
        case 0x08: // array.new_fixed
            try parseArrayNewFixed(consumer: &consumer, sink: &sink)
        case 0x09: // array.new_data
            try parseArrayNewData(consumer: &consumer, sink: &sink)
        case 0x0a: // array.new_elem
            try parseArrayNewElem(consumer: &consumer, sink: &sink)
        case 0x0b, 0x0c, 0x0d: // array.get, array.get_s, array.get_u
            try parseArrayGet(extOp: extOp, consumer: &consumer, sink: &sink)
        case 0x0e: // array.set
            try parseArraySet(consumer: &consumer, sink: &sink)
        case 0x0f: // array.len
            try parseArrayLen(consumer: &consumer, sink: &sink)
        case 0x10: // array.fill
            try parseArrayFill(consumer: &consumer, sink: &sink)
        case 0x11: // array.copy
            try parseArrayCopy(consumer: &consumer, sink: &sink)
        case 0x12: // array.init_data
            try parseArrayInitData(consumer: &consumer, sink: &sink)
        case 0x13: // array.init_elem
            try parseArrayInitElem(consumer: &consumer, sink: &sink)
        case 0x14, 0x15, 0x16, 0x17: // ref.test, ref.test_null, ref.cast, ref.cast_null
            try parseRefTestOrCast(extOp: extOp, consumer: &consumer, sink: &sink)
        case 0x18, 0x19: // br_on_cast, br_on_cast_fail
            try parseBrOnCast(extOp: extOp, consumer: &consumer, sink: &sink)
        case 0x1a: // any.convert_extern
            try parseAnyConvertExtern(consumer: &consumer, sink: &sink)
        case 0x1b: // extern.convert_any
            try parseExternConvertAny(consumer: &consumer, sink: &sink)
        case 0x1c: // ref.i31
            try parseRefI31(consumer: &consumer, sink: &sink)
        case 0x1d: // i31.get_s
            try parseI31Get(isSigned: true, consumer: &consumer, sink: &sink)
        case 0x1e: // i31.get_u
            try parseI31Get(isSigned: false, consumer: &consumer, sink: &sink)
        default:
            throw fail("invalid extended GC op \(extOp)")
        }
    }

    // MARK: - i31 Operations

    private mutating func parseRefI31(consumer: inout Consumer, sink: inout JSC.Wasm.WasmFunctionSinkFacade) throws(WasmFunctionParseError)
    {
        let value = try popExpr("ref.i31")
        guard value.type.isI32 else {
            throw validationFail(
                "ref.i31 value to type \(formatType(value.type, sink: &sink)) expected \(WasmTypeKind.name(of: WasmTypeKind.i32.rawValue))",
                sink: &sink
            )
        }

        try consumer.onRefI31(extOp: currentExtOp, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
        expressionStack.push(
            WasmTypedExpr(type: WasmTypeInfo(abstractRef: WasmTypeKind.reference.rawValue, heapKind: WasmTypeKind.i31ref.rawValue))
        )
    }

    private mutating func parseI31Get(
        isSigned: Bool,
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let opName = isSigned ? "i31.get_s" : "i31.get_u"
        let ref = try popExpr(opName)
        guard isSubtype(ref.type, .i31ref, sink: &sink) else {
            throw validationFail(
                "\(opName) ref to type \(formatType(ref.type, sink: &sink)) expected \(WasmTypeKind.name(of: WasmTypeKind.i31ref.rawValue))",
                sink: &sink
            )
        }

        try consumer.onI31Get(extOp: currentExtOp, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
        expressionStack.push(WasmTypedExpr(type: .i32))
    }

    // MARK: - Array Operations

    private mutating func parseArrayNew(
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let arrayDef = try parseArrayTypeDefinition(operation: "array.new", isNullable: false, sink: &sink)
        let unpackedElementType = arrayDef.fieldInfo.unpackedType

        let size = try popExpr("array.new")
        let value = try popExpr("array.new")
        guard isSubtype(value.type, unpackedElementType, sink: &sink) else {
            throw validationFail(
                "array.new value to type \(formatType(value.type, sink: &sink)) expected \(formatType(unpackedElementType, sink: &sink))",
                sink: &sink
            )
        }
        guard size.type.isI32 else {
            throw validationFail(
                "array.new index to type \(formatType(size.type, sink: &sink)) expected \(WasmTypeKind.name(of: WasmTypeKind.i32.rawValue))",
                sink: &sink
            )
        }

        if unpackedElementType.isV128 {
            try notifyUsesSIMD(consumer: &consumer)
        }

        try consumer.onArrayNew(
            extOp: currentExtOp,
            typeIndex: arrayDef.typeIndex,
            startOffset: currentOpcodeStartingOffset,
            endOffset: reader.offset
        )
        expressionStack.push(WasmTypedExpr(type: arrayDef.arrayRefType))
    }

    private mutating func parseArrayNewDefault(
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let arrayDef = try parseArrayTypeDefinition(operation: "array.new_default", isNullable: false, sink: &sink)
        guard arrayDef.fieldInfo.isDefaultable != 0 else {
            throw validationFail(
                "array.new_default index \(arrayDef.typeIndex) does not reference an array definition with a defaultable type",
                sink: &sink
            )
        }

        let size = try popExpr("array.new_default")
        guard size.type.isI32 else {
            throw validationFail(
                "array.new_default index to type \(formatType(size.type, sink: &sink)) expected \(WasmTypeKind.name(of: WasmTypeKind.i32.rawValue))",
                sink: &sink
            )
        }

        try consumer.onArrayNewDefault(
            extOp: currentExtOp,
            typeIndex: arrayDef.typeIndex,
            startOffset: currentOpcodeStartingOffset,
            endOffset: reader.offset
        )
        expressionStack.push(WasmTypedExpr(type: arrayDef.arrayRefType))
    }

    private mutating func parseArrayNewFixed(
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let arrayDef = try parseArrayTypeDefinition(operation: "array.new_fixed", isNullable: false, sink: &sink)
        let elementType = arrayDef.fieldInfo.unpackedType

        guard let argc = reader.parseVarUInt32() else {
            throw fail("can't get argument count for array.new_fixed")
        }

        let maxArgs = contextInfo.maxArrayNewFixedArgs
        guard argc <= maxArgs else {
            throw validationFail("array_new_fixed can take at most \(maxArgs) operands. Got \(argc)", sink: &sink)
        }

        // currentStackBegin <= expressionStack.count is a parser invariant.
        let sliceSize = expressionStack.count &- currentStackBegin
        guard Int(argc) <= sliceSize else {
            throw validationFail("array_new_fixed: found \(sliceSize) operands on stack; expected \(argc) operands", sink: &sink)
        }

        let argcInt = Int(argc)
        var i = 0
        while i < argcInt {
            // i < argcInt <= expressionStack.count, so stackIndex is in bounds.
            let stackIndex = expressionStack.count &- i &- 1
            let arg = expressionStack.readAt(stackIndex)
            guard isSubtype(arg.type, elementType, sink: &sink) else {
                throw validationFail(
                    "argument type mismatch in array.new_fixed, got \(formatType(arg.type, sink: &sink)), expected a subtype of \(formatType(elementType, sink: &sink))",
                    sink: &sink
                )
            }
            // i < argcInt <= Int.max, so adding 1 cannot overflow.
            i &+= 1
        }
        expressionStack.removeLast(argcInt)

        if elementType.isV128 {
            try notifyUsesSIMD(consumer: &consumer)
        }

        try consumer.onArrayNewFixed(
            extOp: currentExtOp,
            typeIndex: arrayDef.typeIndex,
            elementCount: argc,
            startOffset: currentOpcodeStartingOffset,
            endOffset: reader.offset
        )
        expressionStack.push(WasmTypedExpr(type: arrayDef.arrayRefType))
    }

    private mutating func parseArrayNewData(
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let arrayDef = try parseArrayTypeDefinition(operation: "array.new_data", isNullable: false, sink: &sink)

        if arrayDef.fieldInfo.packedKind == .None && arrayDef.fieldInfo.unpackedType.isRefType {
            throw validationFail(
                "array.new_data expected numeric, packed, or vector type; found \(formatType(arrayDef.fieldInfo.unpackedType, sink: &sink))",
                sink: &sink
            )
        }

        guard let dataIndex = reader.parseVarUInt32() else {
            throw fail("can't get data segment index for array.new_data")
        }
        let dataCount = contextInfo.dataSegmentsCount
        guard dataCount > 0 else {
            throw validationFail("array.new_data in module with no data segments", sink: &sink)
        }
        guard dataIndex < dataCount else {
            // dataCount > 0 is checked immediately above, so subtracting 1 cannot underflow.
            throw validationFail(
                "array.new_data segment index \(dataIndex) is out of bounds (maximum data segment index is \(dataCount &- 1))",
                sink: &sink
            )
        }

        let size = try popExpr("array.new_data")
        guard size.type.isI32 else {
            throw validationFail(
                "array.new_data: size has type \(WasmTypeKind.name(of: size.type.kind)) expected \(WasmTypeKind.name(of: WasmTypeKind.i32.rawValue))",
                sink: &sink
            )
        }

        let offset = try popExpr("array.new_data")
        guard offset.type.isI32 else {
            throw validationFail(
                "array.new_data: offset has type \(WasmTypeKind.name(of: offset.type.kind)) expected \(WasmTypeKind.name(of: WasmTypeKind.i32.rawValue))",
                sink: &sink
            )
        }

        try consumer.onArrayNewData(
            extOp: currentExtOp,
            typeIndex: arrayDef.typeIndex,
            dataIndex: dataIndex,
            startOffset: currentOpcodeStartingOffset,
            endOffset: reader.offset
        )
        expressionStack.push(WasmTypedExpr(type: arrayDef.arrayRefType))
    }

    private mutating func parseArrayNewElem(
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let arrayDef = try parseArrayTypeDefinition(operation: "array.new_elem", isNullable: false, sink: &sink)

        guard let elemSegmentIndex = reader.parseVarUInt32() else {
            throw fail("can't get elements segment index for array.new_elem")
        }
        let numElementsSegments = contextInfo.elementCount
        guard numElementsSegments > 0 else {
            throw validationFail("array.new_elem in module with no elements segments", sink: &sink)
        }
        guard elemSegmentIndex < numElementsSegments else {
            // numElementsSegments > 0 is checked immediately above, so subtracting 1 cannot underflow.
            throw validationFail(
                "array.new_elem segment index \(elemSegmentIndex) is out of bounds (maximum element segment index is \(numElementsSegments &- 1))",
                sink: &sink
            )
        }

        guard arrayDef.fieldInfo.packedKind == .None else {
            throw validationFail("type mismatch in array.new_elem: expected `funcref` or `externref`", sink: &sink)
        }

        let segmentElementType = sink.elementType(elemSegmentIndex)
        let unpackedStorageType = arrayDef.fieldInfo.unpackedType
        guard isSubtype(segmentElementType, unpackedStorageType, sink: &sink) else {
            throw validationFail(
                "type mismatch in array.new_elem: segment elements have type \(formatType(segmentElementType, sink: &sink)) but array.new_elem operation expects elements of type \(formatType(unpackedStorageType, sink: &sink))",
                sink: &sink
            )
        }

        let size = try popExpr("array.new_elem")
        guard size.type.isI32 else {
            throw validationFail(
                "array.new_elem: size has type \(WasmTypeKind.name(of: size.type.kind)) expected \(WasmTypeKind.name(of: WasmTypeKind.i32.rawValue))",
                sink: &sink
            )
        }

        let offset = try popExpr("array.new_elem")
        guard offset.type.isI32 else {
            throw validationFail(
                "array.new_elem: offset has type \(WasmTypeKind.name(of: offset.type.kind)) expected \(WasmTypeKind.name(of: WasmTypeKind.i32.rawValue))",
                sink: &sink
            )
        }

        try consumer.onArrayNewElem(
            extOp: currentExtOp,
            typeIndex: arrayDef.typeIndex,
            elemIndex: elemSegmentIndex,
            startOffset: currentOpcodeStartingOffset,
            endOffset: reader.offset
        )
        expressionStack.push(WasmTypedExpr(type: arrayDef.arrayRefType))
    }

    private mutating func parseArrayGet(
        extOp: UInt32,
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let opName: Swift.String
        switch extOp {
        case 0x0b: opName = "array.get"
        case 0x0c: opName = "array.get_s"
        default: opName = "array.get_u"
        }

        let arrayDef = try parseArrayTypeDefinition(operation: opName, isNullable: true, sink: &sink)
        let isPacked = arrayDef.fieldInfo.packedKind != .None

        if extOp == 0x0c || extOp == 0x0d {
            guard isPacked else {
                let kind = arrayDef.fieldInfo.unpackedType.kind
                throw fail("\(opName) applied to wrong type of array -- expected: i8 or i16, found \(WasmTypeKind.name(of: kind))")
            }
        } else if isPacked {
            throw fail(
                "\(opName) applied to packed array of \(Self.formatPackedKind(arrayDef.fieldInfo.packedKind)) -- use array.get_s or array.get_u"
            )
        }

        let resultType = arrayDef.fieldInfo.unpackedType
        let index = try popExpr("array.get")
        let arrayRef = try popExpr("array.get")
        guard isSubtype(arrayRef.type, arrayDef.arrayRefType, sink: &sink) else {
            throw validationFail(
                "\(opName) arrayref to type \(formatType(arrayRef.type, sink: &sink)) expected \(formatType(arrayDef.arrayRefType, sink: &sink))",
                sink: &sink
            )
        }
        guard index.type.isI32 else {
            throw validationFail(
                "array.get index to type \(formatType(index.type, sink: &sink)) expected \(WasmTypeKind.name(of: WasmTypeKind.i32.rawValue))",
                sink: &sink
            )
        }

        if resultType.isV128 {
            try notifyUsesSIMD(consumer: &consumer)
        }

        try consumer.onArrayGet(
            extOp: extOp,
            typeIndex: arrayDef.typeIndex,
            startOffset: currentOpcodeStartingOffset,
            endOffset: reader.offset
        )
        expressionStack.push(WasmTypedExpr(type: resultType))
    }

    private mutating func parseArraySet(
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let arrayDef = try parseArrayTypeDefinition(operation: "array.set", isNullable: true, sink: &sink)
        let unpackedElementType = arrayDef.fieldInfo.unpackedType

        guard arrayDef.fieldInfo.isMutable != 0 else {
            throw validationFail("array.set index \(arrayDef.typeIndex) does not reference a mutable array definition", sink: &sink)
        }

        let value = try popExpr("array.set")
        let index = try popExpr("array.set")
        let arrayRef = try popExpr("array.set")
        guard isSubtype(arrayRef.type, arrayDef.arrayRefType, sink: &sink) else {
            throw validationFail(
                "array.set arrayref to type \(formatType(arrayRef.type, sink: &sink)) expected \(formatType(arrayDef.arrayRefType, sink: &sink))",
                sink: &sink
            )
        }
        guard index.type.isI32 else {
            throw validationFail(
                "array.set index to type \(formatType(index.type, sink: &sink)) expected \(WasmTypeKind.name(of: WasmTypeKind.i32.rawValue))",
                sink: &sink
            )
        }
        guard isSubtype(value.type, unpackedElementType, sink: &sink) else {
            throw validationFail(
                "array.set value to type \(formatType(value.type, sink: &sink)) expected \(formatType(unpackedElementType, sink: &sink))",
                sink: &sink
            )
        }

        if unpackedElementType.isV128 {
            try notifyUsesSIMD(consumer: &consumer)
        }

        try consumer.onArraySet(
            extOp: currentExtOp,
            typeIndex: arrayDef.typeIndex,
            startOffset: currentOpcodeStartingOffset,
            endOffset: reader.offset
        )
    }

    private mutating func parseArrayLen(
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let arrayRef = try popExpr("array.len")
        guard isSubtype(arrayRef.type, .arrayref, sink: &sink) else {
            throw validationFail("array.len value to type \(formatType(arrayRef.type, sink: &sink)) expected arrayref", sink: &sink)
        }

        try consumer.onArrayLen(extOp: currentExtOp, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
        expressionStack.push(WasmTypedExpr(type: .i32))
    }

    private mutating func parseArrayFill(
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let arrayDef = try parseArrayTypeDefinition(operation: "array.fill", isNullable: true, sink: &sink)
        let unpackedElementType = arrayDef.fieldInfo.unpackedType

        guard arrayDef.fieldInfo.isMutable != 0 else {
            throw validationFail("array.fill index \(arrayDef.typeIndex) does not reference a mutable array definition", sink: &sink)
        }

        let size = try popExpr("array.fill")
        let value = try popExpr("array.fill")
        let offset = try popExpr("array.fill")
        let arrayRef = try popExpr("array.fill")
        guard isSubtype(arrayRef.type, arrayDef.arrayRefType, sink: &sink) else {
            throw validationFail(
                "array.fill arrayref to type \(formatType(arrayRef.type, sink: &sink)) expected \(formatType(arrayDef.arrayRefType, sink: &sink))",
                sink: &sink
            )
        }
        guard offset.type.isI32 else {
            throw validationFail(
                "array.fill offset to type \(formatType(offset.type, sink: &sink)) expected \(WasmTypeKind.name(of: WasmTypeKind.i32.rawValue))",
                sink: &sink
            )
        }
        guard isSubtype(value.type, unpackedElementType, sink: &sink) else {
            throw validationFail(
                "array.fill value to type \(formatType(value.type, sink: &sink)) expected \(formatType(unpackedElementType, sink: &sink))",
                sink: &sink
            )
        }
        guard size.type.isI32 else {
            throw validationFail(
                "array.fill size to type \(formatType(size.type, sink: &sink)) expected \(WasmTypeKind.name(of: WasmTypeKind.i32.rawValue))",
                sink: &sink
            )
        }

        if unpackedElementType.isV128 {
            try notifyUsesSIMD(consumer: &consumer)
        }

        try consumer.onArrayFill(
            extOp: currentExtOp,
            typeIndex: arrayDef.typeIndex,
            startOffset: currentOpcodeStartingOffset,
            endOffset: reader.offset
        )
    }

    private mutating func parseArrayCopy(
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let dstDef = try parseArrayTypeDefinition(operation: "array.copy", isNullable: true, sink: &sink)
        let srcDef = try parseArrayTypeDefinition(operation: "array.copy", isNullable: true, sink: &sink)

        guard dstDef.fieldInfo.isMutable != 0 else {
            throw validationFail("array.copy index \(dstDef.typeIndex) does not reference a mutable array definition", sink: &sink)
        }
        guard isStorageSubtype(srcDef.fieldInfo, dstDef.fieldInfo, sink: &sink) else {
            throw validationFail(
                "array.copy src index \(srcDef.typeIndex) does not reference a subtype of dst index \(dstDef.typeIndex)",
                sink: &sink
            )
        }

        let size = try popExpr("array.copy")
        let srcOffset = try popExpr("array.copy")
        let src = try popExpr("array.copy")
        let dstOffset = try popExpr("array.copy")
        let dst = try popExpr("array.copy")
        guard isSubtype(dst.type, dstDef.arrayRefType, sink: &sink) else {
            throw validationFail(
                "array.copy dst to type \(formatType(dst.type, sink: &sink)) expected \(formatType(dstDef.arrayRefType, sink: &sink))",
                sink: &sink
            )
        }
        guard dstOffset.type.isI32 else {
            throw validationFail(
                "array.copy dstOffset to type \(formatType(dstOffset.type, sink: &sink)) expected \(WasmTypeKind.name(of: WasmTypeKind.i32.rawValue))",
                sink: &sink
            )
        }
        guard isSubtype(src.type, srcDef.arrayRefType, sink: &sink) else {
            throw validationFail(
                "array.copy src to type \(formatType(src.type, sink: &sink)) expected \(formatType(srcDef.arrayRefType, sink: &sink))",
                sink: &sink
            )
        }
        guard srcOffset.type.isI32 else {
            throw validationFail(
                "array.copy srcOffset to type \(formatType(srcOffset.type, sink: &sink)) expected \(WasmTypeKind.name(of: WasmTypeKind.i32.rawValue))",
                sink: &sink
            )
        }
        guard size.type.isI32 else {
            throw validationFail(
                "array.copy size to type \(formatType(size.type, sink: &sink)) expected \(WasmTypeKind.name(of: WasmTypeKind.i32.rawValue))",
                sink: &sink
            )
        }

        try consumer.onArrayCopy(
            extOp: currentExtOp,
            dstTypeIndex: dstDef.typeIndex,
            srcTypeIndex: srcDef.typeIndex,
            startOffset: currentOpcodeStartingOffset,
            endOffset: reader.offset
        )
    }

    private mutating func parseArrayInitElem(
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let dstDef = try parseArrayTypeDefinition(operation: "array.init_elem", isNullable: true, sink: &sink)
        let elemSegmentIndex = try parseElementIndex(sink: &sink)

        let segmentElementType = sink.elementType(elemSegmentIndex)
        let unpackedElementType = dstDef.fieldInfo.unpackedType
        guard dstDef.fieldInfo.isMutable != 0 else {
            throw validationFail("array.init_elem index \(dstDef.typeIndex) does not reference a mutable array definition", sink: &sink)
        }
        guard isSubtype(segmentElementType, unpackedElementType, sink: &sink) else {
            throw validationFail(
                "type mismatch in array.init_elem: segment elements have type \(formatType(segmentElementType, sink: &sink)) but array.init_elem operation expects elements of type \(formatType(unpackedElementType, sink: &sink))",
                sink: &sink
            )
        }

        let size = try popExpr("array.init_elem")
        let srcOffset = try popExpr("array.init_elem")
        let dstOffset = try popExpr("array.init_elem")
        let dst = try popExpr("array.init_elem")
        guard isSubtype(dst.type, dstDef.arrayRefType, sink: &sink) else {
            throw validationFail(
                "array.init_elem dst to type \(formatType(dst.type, sink: &sink)) expected \(formatType(dstDef.arrayRefType, sink: &sink))",
                sink: &sink
            )
        }
        guard dstOffset.type.isI32 else {
            throw validationFail(
                "array.init_elem dstOffset to type \(formatType(dstOffset.type, sink: &sink)) expected \(WasmTypeKind.name(of: WasmTypeKind.i32.rawValue))",
                sink: &sink
            )
        }
        guard srcOffset.type.isI32 else {
            throw validationFail(
                "array.init_elem srcOffset to type \(formatType(srcOffset.type, sink: &sink)) expected \(WasmTypeKind.name(of: WasmTypeKind.i32.rawValue))",
                sink: &sink
            )
        }
        guard size.type.isI32 else {
            throw validationFail(
                "array.init_elem size to type \(formatType(size.type, sink: &sink)) expected \(WasmTypeKind.name(of: WasmTypeKind.i32.rawValue))",
                sink: &sink
            )
        }

        try consumer.onArrayInitElem(
            extOp: currentExtOp,
            dstTypeIndex: dstDef.typeIndex,
            elemIndex: elemSegmentIndex,
            startOffset: currentOpcodeStartingOffset,
            endOffset: reader.offset
        )
    }

    private mutating func parseArrayInitData(
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let dstDef = try parseArrayTypeDefinition(operation: "array.init_data", isNullable: true, sink: &sink)
        let dataSegmentIndex = try parseDataSegmentIndex(sink: &sink)

        guard dstDef.fieldInfo.isMutable != 0 else {
            throw validationFail("array.init_data index \(dstDef.typeIndex) does not reference a mutable array definition", sink: &sink)
        }
        if dstDef.fieldInfo.packedKind == .None && dstDef.fieldInfo.unpackedType.isRefType {
            throw validationFail(
                "array.init_data index \(dstDef.typeIndex) must refer to an array definition with numeric or vector type",
                sink: &sink
            )
        }

        let size = try popExpr("array.init_data")
        let srcOffset = try popExpr("array.init_data")
        let dstOffset = try popExpr("array.init_data")
        let dst = try popExpr("array.init_data")
        guard isSubtype(dst.type, dstDef.arrayRefType, sink: &sink) else {
            throw validationFail(
                "array.init_data dst to type \(formatType(dst.type, sink: &sink)) expected \(formatType(dstDef.arrayRefType, sink: &sink))",
                sink: &sink
            )
        }
        guard dstOffset.type.isI32 else {
            throw validationFail(
                "array.init_data dstOffset to type \(formatType(dstOffset.type, sink: &sink)) expected \(WasmTypeKind.name(of: WasmTypeKind.i32.rawValue))",
                sink: &sink
            )
        }
        guard srcOffset.type.isI32 else {
            throw validationFail(
                "array.init_data srcOffset to type \(formatType(srcOffset.type, sink: &sink)) expected \(WasmTypeKind.name(of: WasmTypeKind.i32.rawValue))",
                sink: &sink
            )
        }
        guard size.type.isI32 else {
            throw validationFail(
                "array.init_data size to type \(formatType(size.type, sink: &sink)) expected \(WasmTypeKind.name(of: WasmTypeKind.i32.rawValue))",
                sink: &sink
            )
        }

        try consumer.onArrayInitData(
            extOp: currentExtOp,
            dstTypeIndex: dstDef.typeIndex,
            dataIndex: dataSegmentIndex,
            startOffset: currentOpcodeStartingOffset,
            endOffset: reader.offset
        )
    }

    // MARK: - Struct Operations

    private mutating func parseStructNew(
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let (typeIndex, summary) = try parseStructTypeSummary(operation: "struct.new", sink: &sink)
        let fieldCount = summary.countA

        // currentStackBegin <= expressionStack.count is a parser invariant.
        let sliceSize = expressionStack.count &- currentStackBegin
        guard Int(fieldCount) <= sliceSize else {
            throw fail(
                "struct.new \(typeIndex) requires \(fieldCount) values, but the expression stack currently holds \(sliceSize) values"
            )
        }

        let fieldCountInt = Int(fieldCount)
        var hasV128Args = false
        var i = 0
        while i < fieldCountInt {
            // i < fieldCountInt <= expressionStack.count, so both indices are in bounds.
            let stackIndex = expressionStack.count &- i &- 1
            let fieldIndex = fieldCount &- UInt32(i) &- 1
            let arg = expressionStack.readAt(stackIndex)
            let fieldInfo = sink.rttFieldInfo(typeIndex, fieldIndex)
            let fieldType = fieldInfo.unpackedType
            guard isSubtype(arg.type, fieldType, sink: &sink) else {
                throw validationFail(
                    "argument type mismatch in struct.new, got \(formatType(arg.type, sink: &sink)), expected \(formatType(fieldType, sink: &sink))",
                    sink: &sink
                )
            }
            if fieldType.isV128 {
                hasV128Args = true
            }
            // i < fieldCountInt <= Int.max, so adding 1 cannot overflow.
            i &+= 1
        }
        expressionStack.removeLast(fieldCountInt)

        if hasV128Args {
            try notifyUsesSIMD(consumer: &consumer)
        }

        try consumer.onStructNew(
            extOp: currentExtOp,
            typeIndex: typeIndex,
            fieldCount: fieldCount,
            startOffset: currentOpcodeStartingOffset,
            endOffset: reader.offset
        )
        expressionStack.push(WasmTypedExpr(type: WasmTypeInfo(concreteRef: WasmTypeKind.reference.rawValue, rttHandle: summary.handle)))
    }

    private mutating func parseStructNewDefault(
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let (typeIndex, summary) = try parseStructTypeSummary(operation: "struct.new_default", sink: &sink)
        let fieldCount = summary.countA

        var i: UInt32 = 0
        while i < fieldCount {
            let fieldInfo = sink.rttFieldInfo(typeIndex, i)
            guard fieldInfo.isDefaultable != 0 else {
                let storageText =
                    fieldInfo.packedKind != .None
                    ? Self.formatPackedKind(fieldInfo.packedKind)
                    : formatTypeKind(fieldInfo.unpackedType)
                throw fail("struct.new_default \(typeIndex) requires all fields to be defaultable, but field \(i) has type \(storageText)")
            }
            // i < fieldCount <= maxStructFieldCount, so adding 1 cannot overflow.
            i &+= 1
        }

        try consumer.onStructNewDefault(
            extOp: currentExtOp,
            typeIndex: typeIndex,
            startOffset: currentOpcodeStartingOffset,
            endOffset: reader.offset
        )
        expressionStack.push(WasmTypedExpr(type: WasmTypeInfo(concreteRef: WasmTypeKind.reference.rawValue, rttHandle: summary.handle)))
    }

    private mutating func parseStructGet(
        extOp: UInt32,
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let opName: Swift.String
        switch extOp {
        case 0x02: opName = "struct.get"
        case 0x03: opName = "struct.get_s"
        default: opName = "struct.get_u"
        }

        let input = try parseStructFieldManipulation(operation: opName, sink: &sink)
        let isPacked = input.fieldInfo.packedKind != .None

        if extOp == 0x03 || extOp == 0x04 {
            guard isPacked else {
                let kind = input.fieldInfo.unpackedType.kind
                throw fail("\(opName) applied to wrong type of struct -- expected: i8 or i16, found \(WasmTypeKind.name(of: kind))")
            }
        } else if isPacked {
            // Preserve historical diagnostic wording ("packed array of").
            throw fail(
                "\(opName) applied to packed array of \(Self.formatPackedKind(input.fieldInfo.packedKind)) -- use struct.get_s or struct.get_u"
            )
        }

        let resultType = input.fieldInfo.unpackedType
        if resultType.isV128 {
            try notifyUsesSIMD(consumer: &consumer)
        }

        try consumer.onStructGet(
            extOp: extOp,
            structTypeIndex: input.structTypeIndex,
            fieldIndex: input.fieldIndex,
            startOffset: currentOpcodeStartingOffset,
            endOffset: reader.offset
        )
        expressionStack.push(WasmTypedExpr(type: resultType))
    }

    private mutating func parseStructSet(
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let value = try popExpr("struct.set value")
        let input = try parseStructFieldManipulation(operation: "struct.set", sink: &sink)

        guard input.fieldInfo.isMutable != 0 else {
            throw fail("the field \(input.fieldIndex) can't be set because it is immutable")
        }
        let unpackedType = input.fieldInfo.unpackedType
        guard isSubtype(value.type, unpackedType, sink: &sink) else {
            throw fail("type mismatch in struct.set")
        }

        if unpackedType.isV128 {
            try notifyUsesSIMD(consumer: &consumer)
        }

        try consumer.onStructSet(
            extOp: currentExtOp,
            structTypeIndex: input.structTypeIndex,
            fieldIndex: input.fieldIndex,
            startOffset: currentOpcodeStartingOffset,
            endOffset: reader.offset
        )
    }

    // MARK: - Casts & Conversions

    private mutating func parseRefTestOrCast(
        extOp: UInt32,
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let isCast = extOp == 0x16 || extOp == 0x17
        let allowNull = extOp == 0x15 || extOp == 0x17
        let opName = isCast ? "ref.cast" : "ref.test"

        guard let heapType = parseHeapType(sink: &sink) else {
            throw fail("can't get heap type for \(opName)")
        }

        let ref = try popExpr(opName)
        guard ref.type.isRefType else {
            throw validationFail("\(opName) to type \(formatType(ref.type, sink: &sink)) expected a reference type", sink: &sink)
        }

        let resultKind = allowNull ? WasmTypeKind.refNull.rawValue : WasmTypeKind.reference.rawValue
        let resultType: WasmTypeInfo
        if heapType < 0 {
            let kind = Int8(truncatingIfNeeded: heapType)
            resultType = WasmTypeInfo(abstractRef: resultKind, heapKind: kind)
            switch kind {
            case WasmTypeKind.funcref.rawValue, WasmTypeKind.nofuncref.rawValue:
                guard isSubtype(ref.type, .funcref, sink: &sink) else {
                    throw validationFail("\(opName) to type \(formatType(ref.type, sink: &sink)) expected a funcref", sink: &sink)
                }
            case WasmTypeKind.externref.rawValue, WasmTypeKind.noexternref.rawValue:
                guard isSubtype(ref.type, .externref, sink: &sink) else {
                    throw validationFail("\(opName) to type \(formatType(ref.type, sink: &sink)) expected an externref", sink: &sink)
                }
            case WasmTypeKind.exnref.rawValue, WasmTypeKind.noexnref.rawValue:
                guard isSubtype(ref.type, .exnref, sink: &sink) else {
                    throw validationFail("\(opName) to type \(formatType(ref.type, sink: &sink)) expected an exnref", sink: &sink)
                }
            default:
                // Preserve historical diagnostic wording ("ref.cast") for both ref.test and ref.cast.
                guard isSubtype(ref.type, .anyref, sink: &sink) else {
                    throw validationFail("ref.cast to type \(formatType(ref.type, sink: &sink)) expected a subtype of anyref", sink: &sink)
                }
            }
        } else {
            let sigIndex = UInt32(bitPattern: heapType)
            let summary = sink.rttSummary(sigIndex)
            if summary.kind == .Function {
                guard isSubtype(ref.type, .funcref, sink: &sink) else {
                    throw validationFail("\(opName) to type \(formatType(ref.type, sink: &sink)) expected a funcref", sink: &sink)
                }
            } else {
                guard isSubtype(ref.type, .anyref, sink: &sink) else {
                    throw validationFail("\(opName) to type \(formatType(ref.type, sink: &sink)) expected a subtype of anyref", sink: &sink)
                }
            }
            resultType = WasmTypeInfo(concreteRef: resultKind, rttHandle: summary.handle)
        }

        try consumer.onRefTestOrCast(
            extOp: extOp,
            allowNull: allowNull,
            heapType: heapType,
            startOffset: currentOpcodeStartingOffset,
            endOffset: reader.offset
        )
        if isCast {
            expressionStack.push(WasmTypedExpr(type: resultType))
        } else {
            expressionStack.push(WasmTypedExpr(type: .i32))
        }
    }

    private mutating func parseBrOnCast(
        extOp: UInt32,
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let isFail = extOp == 0x19
        let opName = isFail ? "br_on_cast_fail" : "br_on_cast"

        guard let castFlags = reader.parseUInt8() else {
            throw validationFail("can't get flags byte for \(opName)", sink: &sink)
        }
        guard (castFlags & 0xFC) == 0 else {
            throw validationFail("reserved bits set in flags byte for \(opName)", sink: &sink)
        }
        let hasNull1 = (castFlags & 0x1) != 0
        let hasNull2 = (castFlags & 0x2) != 0

        let target = try parseBranchTarget()

        guard let heapType1 = parseHeapType(sink: &sink) else {
            throw fail("can't get first heap type for \(opName)")
        }
        guard let heapType2 = parseHeapType(sink: &sink) else {
            throw fail("can't get second heap type for \(opName)")
        }

        let srcType = Self.makeRefType(isNullable: hasNull1, heapType: heapType1, sink: &sink)
        let dstType = Self.makeRefType(isNullable: hasNull2, heapType: heapType2, sink: &sink)

        guard expressionStack.count > currentStackBegin else {
            throw fail("can't pop empty stack in \(opName)")
        }
        let ref = expressionStack.removeLast()

        guard isSubtype(ref.type, srcType, sink: &sink) else {
            throw validationFail(
                "\(opName) to type \(formatType(ref.type, sink: &sink)) expected a reference type with source heaptype",
                sink: &sink
            )
        }
        guard isSubtype(dstType, srcType, sink: &sink) else {
            throw validationFail("target heaptype was not a subtype of source heaptype for \(opName)", sink: &sink)
        }

        let nonNullDiffType = Self.makeRefType(isNullable: hasNull1 && !hasNull2, heapType: heapType1, sink: &sink)
        let branchTargetType = !isFail ? dstType : nonNullDiffType
        let nonTakenType = !isFail ? nonNullDiffType : dstType

        expressionStack.push(WasmTypedExpr(type: branchTargetType))
        // target < controlStack.count verified by parseBranchTarget.
        let targetEntry = controlStack.readAt(controlStack.count &- 1 &- Int(target))
        try checkBranchTarget(targetEntry, isConditional: true, sink: &sink)

        _ = expressionStack.removeLast()
        expressionStack.push(WasmTypedExpr(type: nonTakenType))

        try consumer.onBrOnCast(
            extOp: extOp,
            targetDepth: target,
            hasNull1: hasNull1,
            hasNull2: hasNull2,
            heapType1: heapType1,
            heapType2: heapType2,
            isFail: isFail,
            startOffset: currentOpcodeStartingOffset,
            endOffset: reader.offset
        )
    }

    private mutating func parseAnyConvertExtern(
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let reference = try popExpr("any.convert_extern")
        guard isSubtype(reference.type, .externref, sink: &sink) else {
            throw validationFail(
                "any.convert_extern reference to type \(formatType(reference.type, sink: &sink)) expected \(formatType(.externref, sink: &sink))",
                sink: &sink
            )
        }

        try consumer.onConvertExternAny(extOp: currentExtOp, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
        let resultKind = reference.type.isNullable ? WasmTypeKind.refNull.rawValue : WasmTypeKind.reference.rawValue
        expressionStack.push(WasmTypedExpr(type: WasmTypeInfo(abstractRef: resultKind, heapKind: WasmTypeKind.anyref.rawValue)))
    }

    private mutating func parseExternConvertAny(
        consumer: inout Consumer,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) {
        let reference = try popExpr("extern.convert_any")
        guard isSubtype(reference.type, .anyref, sink: &sink) else {
            throw validationFail(
                "extern.convert_any reference to type \(formatType(reference.type, sink: &sink)) expected \(WasmTypeKind.name(of: WasmTypeKind.anyref.rawValue))",
                sink: &sink
            )
        }

        try consumer.onConvertExternAny(extOp: currentExtOp, startOffset: currentOpcodeStartingOffset, endOffset: reader.offset)
        let resultKind = reference.type.isNullable ? WasmTypeKind.refNull.rawValue : WasmTypeKind.reference.rawValue
        expressionStack.push(WasmTypedExpr(type: WasmTypeInfo(abstractRef: resultKind, heapKind: WasmTypeKind.externref.rawValue)))
    }

    // MARK: - GC Immediate Helpers

    private struct ParsedArrayTypeDefinition {
        let typeIndex: UInt32
        let fieldInfo: JSC.Wasm.WasmFieldInfo
        let arrayRefType: WasmTypeInfo
    }

    private struct ParsedStructFieldManipulation {
        let structTypeIndex: UInt32
        let fieldIndex: UInt32
        let fieldInfo: JSC.Wasm.WasmFieldInfo
    }

    @inline(always)
    private mutating func isStorageSubtype(
        _ sub: JSC.Wasm.WasmFieldInfo,
        _ parent: JSC.Wasm.WasmFieldInfo,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) -> Bool {
        if sub.packedKind != .None || parent.packedKind != .None {
            return sub.packedKind == parent.packedKind
        }
        return isSubtype(sub.unpackedType, parent.unpackedType, sink: &sink)
    }

    @inline(always)
    private static func formatPackedKind(_ packedKind: JSC.Wasm.WasmPackedType) -> Swift.String {
        switch packedKind {
        case .I8: return "I8"
        case .I16: return "I16"
        default: return "Unknown"
        }
    }

    @inline(always)
    private static func makeRefType(
        isNullable: Bool,
        heapType: Int32,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) -> WasmTypeInfo {
        let kind = isNullable ? WasmTypeKind.refNull.rawValue : WasmTypeKind.reference.rawValue
        if heapType < 0 {
            return WasmTypeInfo(abstractRef: kind, heapKind: Int8(truncatingIfNeeded: heapType))
        }
        return WasmTypeInfo(concreteRef: kind, rttHandle: sink.rttCanonicalHandle(UInt32(bitPattern: heapType)))
    }

    private mutating func parseArrayTypeDefinition(
        operation: Swift.String,
        isNullable: Bool,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) -> ParsedArrayTypeDefinition {
        guard let rawTypeIndex = reader.parseVarUInt32() else {
            throw fail("can't get type index for \(operation)")
        }
        guard rawTypeIndex < contextInfo.typeCount else {
            throw validationFail("\(operation) index \(rawTypeIndex) is out of bounds", sink: &sink)
        }
        let fieldInfo = sink.rttArrayElementInfo(rawTypeIndex)
        guard fieldInfo.status == 0 else {
            throw validationFail("\(operation) index \(rawTypeIndex) does not reference an array definition", sink: &sink)
        }

        let refKind = isNullable ? WasmTypeKind.refNull.rawValue : WasmTypeKind.reference.rawValue
        let arrayRefType = WasmTypeInfo(concreteRef: refKind, rttHandle: fieldInfo.rttHandle)

        return ParsedArrayTypeDefinition(
            typeIndex: rawTypeIndex,
            fieldInfo: fieldInfo,
            arrayRefType: arrayRefType
        )
    }

    private mutating func parseStructTypeSummary(
        operation: Swift.String,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) -> (UInt32, JSC.Wasm.WasmFunctionRTTSummary) {
        guard let typeIndex = reader.parseVarUInt32() else {
            throw fail("can't get type index for \(operation)")
        }
        guard typeIndex < contextInfo.typeCount else {
            throw validationFail("\(operation) index \(typeIndex) is out of bound", sink: &sink)
        }
        let summary = sink.rttSummary(typeIndex)
        guard summary.kind == .Struct else {
            throw validationFail("\(operation): invalid type index \(typeIndex)", sink: &sink)
        }
        return (typeIndex, summary)
    }

    private mutating func parseStructFieldManipulation(
        operation: Swift.String,
        sink: inout JSC.Wasm.WasmFunctionSinkFacade
    ) throws(WasmFunctionParseError) -> ParsedStructFieldManipulation {
        guard let structTypeIndex = reader.parseVarUInt32() else {
            throw fail("can't get type index for \(operation)")
        }
        guard structTypeIndex < contextInfo.typeCount else {
            throw validationFail("\(operation) index \(structTypeIndex) is out of bound", sink: &sink)
        }
        guard let fieldIndex = reader.parseVarUInt32() else {
            if sink.rttSummary(structTypeIndex).kind != .Struct {
                throw validationFail("\(operation): invalid type index \(structTypeIndex)", sink: &sink)
            }
            throw fail("can't get type index for \(operation)")
        }
        let fieldInfo = sink.rttFieldInfo(structTypeIndex, fieldIndex)
        if fieldInfo.status != 0 {
            if fieldInfo.status == 1 {
                throw validationFail("\(operation): invalid type index \(structTypeIndex)", sink: &sink)
            }
            throw fail("\(operation) field immediate \(fieldIndex) is out of bounds")
        }

        let structRef = try popExpr("struct reference")
        let expectedStructRefType = WasmTypeInfo(concreteRef: WasmTypeKind.refNull.rawValue, rttHandle: fieldInfo.rttHandle)
        guard isSubtype(structRef.type, expectedStructRefType, sink: &sink) else {
            throw validationFail(
                "\(operation) structref to type \(formatType(structRef.type, sink: &sink)) expected \(formatType(expectedStructRefType, sink: &sink))",
                sink: &sink
            )
        }

        return ParsedStructFieldManipulation(
            structTypeIndex: structTypeIndex,
            fieldIndex: fieldIndex,
            fieldInfo: fieldInfo
        )
    }
}

#endif // _pointerBitWidth(_64)
