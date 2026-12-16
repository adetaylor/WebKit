// Copyright (C) 2016-2026 Apple Inc. All rights reserved.
// Copyright (C) 2023 Igalia S.L. All rights reserved.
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

struct WasmConstExprValidationResult {
    let consumedBytes: Int
    let maxStackHeight: UInt32
}

enum WasmConstExprValidationOutcome {
    case valid(WasmConstExprValidationResult)
    case error(Swift.String)
}

func validateExtendedConstantExpression(
    source: Span<UInt8>,
    offsetInSource: Int,
    expectedType: JSC.Wasm.WasmType,
    config: JSC.Wasm.WasmParserConfig,
    client: inout JSC.Wasm.WasmStreamingClientFacade
) -> WasmConstExprValidationOutcome {
    var validator = WasmConstExprValidator(
        source: source,
        offsetInSource: offsetInSource,
        expectedType: expectedType,
        config: config
    )
    return validator.validate(client: &client)
}

// MARK: - WasmConstExprValidator

private struct WasmConstExprValidator: ~Copyable, ~Escapable {
    private enum Op {
        static let nop: UInt8 = 0x01
        static let block: UInt8 = 0x02
        static let loop: UInt8 = 0x03
        static let `if`: UInt8 = 0x04
        static let end: UInt8 = 0x0B
        static let br: UInt8 = 0x0C
        static let brIf: UInt8 = 0x0D
        static let drop: UInt8 = 0x1A
        static let getLocal: UInt8 = 0x20
        static let setLocal: UInt8 = 0x21
        static let teeLocal: UInt8 = 0x22
        static let getGlobal: UInt8 = 0x23
        static let tableGet: UInt8 = 0x25
        static let tableSet: UInt8 = 0x26
        static let i32Const: UInt8 = 0x41
        static let i64Const: UInt8 = 0x42
        static let f32Const: UInt8 = 0x43
        static let f64Const: UInt8 = 0x44
        static let i32Add: UInt8 = 0x6A
        static let i32Sub: UInt8 = 0x6B
        static let i32Mul: UInt8 = 0x6C
        static let i64Add: UInt8 = 0x7C
        static let i64Sub: UInt8 = 0x7D
        static let i64Mul: UInt8 = 0x7E
        static let refNull: UInt8 = 0xD0
        static let refFunc: UInt8 = 0xD2
        static let extGC: UInt8 = 0xFB
        static let extSIMD: UInt8 = 0xFD
    }

    private enum ExtGCOp: UInt32 {
        case structNew = 0
        case structNewDefault = 1
        case structGet = 2
        case structGetS = 3
        case structGetU = 4
        case structSet = 5
        case arrayNew = 6
        case arrayNewDefault = 7
        case arrayNewFixed = 8
        case arrayNewData = 9
        case arrayNewElem = 10
        case arrayGet = 11
        case arrayGetS = 12
        case arrayGetU = 13
        case arraySet = 14
        case arrayLen = 15
        case arrayFill = 16
        case arrayCopy = 17
        case arrayInitData = 18
        case arrayInitElem = 19
        case refTest = 20
        case refTestNull = 21
        case refCast = 22
        case refCastNull = 23
        case brOnCast = 24
        case brOnCastFail = 25
        case anyConvertExtern = 26
        case externConvertAny = 27
        case refI31 = 28
        case i31GetS = 29
        case i31GetU = 30
    }

    private static let simdV128ConstOp: UInt32 = 12

    private struct InlineConstExprStack: ~Copyable {
        private static let inlineCapacity = 8
        private var inlineStorage = InlineArray<8, JSC.Wasm.WasmType>(repeating: .i32)
        private var spillStorage = UniqueArray<JSC.Wasm.WasmType>()
        var count: Int = 0

        @inline(always)
        mutating func append(_ value: JSC.Wasm.WasmType) {
            if count < Self.inlineCapacity {
                inlineStorage[count] = value
                // count < inlineCapacity == 8, so adding 1 cannot overflow.
                count &+= 1
            } else {
                appendSpill(value)
            }
        }

        @inline(never)
        private mutating func appendSpill(_ value: JSC.Wasm.WasmType) {
            spillStorage.append(value)
            // Stack height is bounded by maxModuleSize, so adding 1 cannot overflow.
            count &+= 1
        }

        @inline(always)
        mutating func popLast() -> JSC.Wasm.WasmType? {
            if count == 0 {
                return nil
            }
            // count > 0 guarantees count - 1 >= 0.
            count &-= 1
            if count < Self.inlineCapacity {
                return inlineStorage[count]
            }
            return popSpill()
        }

        @inline(never)
        private mutating func popSpill() -> JSC.Wasm.WasmType {
            spillStorage.removeLast()
        }

        @inline(always)
        mutating func removeLast(_ n: Int) {
            assert(n >= 0 && n <= count)
            let newCount = count &- n
            if count > Self.inlineCapacity {
                removeLastSpill(newCount)
            }
            count = newCount
        }

        @inline(never)
        private mutating func removeLastSpill(_ newCount: Int) {
            let newSpillCount = newCount > Self.inlineCapacity ? newCount &- Self.inlineCapacity : 0
            let dropCount = spillStorage.count &- newSpillCount
            if dropCount > 0 {
                spillStorage.removeLast(dropCount)
            }
        }

        subscript(_ index: Int) -> JSC.Wasm.WasmType {
            @inline(always)
            get {
                assert(index >= 0 && index < count)
                if index < Self.inlineCapacity {
                    return inlineStorage[index]
                }
                return spillStorage[index &- Self.inlineCapacity]
            }
            @inline(always)
            set {
                assert(index >= 0 && index < count)
                if index < Self.inlineCapacity {
                    inlineStorage[index] = newValue
                } else {
                    spillStorage[index &- Self.inlineCapacity] = newValue
                }
            }
        }
    }

    private var reader: WasmBinaryReader
    private let offsetInSource: Int
    private let expectedType: JSC.Wasm.WasmType
    private let config: JSC.Wasm.WasmParserConfig
    private var expressionStack = InlineConstExprStack()
    private var declaredFunctions: [UInt32]
    private var maxStackHeight: UInt32 = 0
    private var shouldError = false
    private var finished = false

    @_lifetime(copy source)
    init(
        source: Span<UInt8>,
        offsetInSource: Int,
        expectedType: JSC.Wasm.WasmType,
        config: JSC.Wasm.WasmParserConfig
    ) {
        self.reader = WasmBinaryReader(source: source)
        self.offsetInSource = offsetInSource
        self.expectedType = expectedType
        self.config = config
        self.declaredFunctions = []
    }

    mutating func validate(client: inout JSC.Wasm.WasmStreamingClientFacade) -> WasmConstExprValidationOutcome {
        while !finished {
            guard let opByte = reader.parseUInt8() else {
                return .error(parserFail("can't decode opcode"))
            }
            guard WasmOpcode.isValid(opByte) else {
                return .error(parserFail("invalid opcode \(opByte)"))
            }

            if let error = parseExpression(op: opByte, client: &client) {
                return .error(error)
            }

            if opByte == Op.nop {
                shouldError = true
            }
            let currentHeight = UInt32(expressionStack.count)
            if currentHeight > maxStackHeight {
                maxStackHeight = currentHeight
            }
        }

        if shouldError {
            return .error(constExprFail("Invalid instruction for constant expression"))
        }

        for functionIndex in declaredFunctions {
            client.addDeclaredFunction(functionIndex)
        }

        return .valid(WasmConstExprValidationResult(consumedBytes: reader.offset, maxStackHeight: maxStackHeight))
    }

    // MARK: - Error Formatting

    private func parserFail(_ message: Swift.String) -> Swift.String {
        "WebAssembly.Module doesn't parse at byte \(reader.offset): \(message)"
    }

    private func constExprFail(_ message: Swift.String) -> Swift.String {
        // Module size is bounded by maxModuleSize (1 GiB), so offsetInSource + reader.offset cannot overflow.
        let moduleOffset = offsetInSource &+ reader.offset
        return "WebAssembly.Module doesn't parse at byte \(moduleOffset): \(message)"
    }

    private func validationFail(_ message: Swift.String) -> Swift.String {
        "WebAssembly.Module doesn't validate: \(message)"
    }

    private func formatType(_ type: JSC.Wasm.WasmType, client: inout JSC.Wasm.WasmStreamingClientFacade) -> Swift.String {
        if type.isRef {
            var result = "(ref "
            if type.isNullable {
                result += "null "
            }
            let typeIndex = type.index
            let kindOrRTT = JSC.Wasm.wasmTypeIndexKindOrRTT(typeIndex)
            if kindOrRTT < 0 {
                result += WasmTypeKind(rawValue: kindOrRTT)?.heapTypeName ?? ""
            } else {
                switch kindOrRTT {
                case 0:
                    result += "<func:"
                case 1:
                    result += "<array:"
                default:
                    result += "<struct:"
                }
                let typeCount = client.typeCount()
                for i in 0..<typeCount where client.rttTypeIndex(i) == typeIndex {
                    result += "\(i)"
                    break
                }
                result += ">"
            }
            result += ")"
            return result
        }
        return type.kindName
    }

    private func formatExpectedBlockSignature() -> Swift.String {
        if expectedType.isVoid {
            return "() -> []"
        }
        return "() -> [\(expectedType.kindName)]"
    }

    // MARK: - Expression Dispatch

    private mutating func parseExpression(
        op: UInt8,
        client: inout JSC.Wasm.WasmStreamingClientFacade
    ) -> Swift.String? {
        switch op {
        case Op.i32Const:
            guard reader.parseVarInt32() != nil else {
                return parserFail("can't parse 32-bit constant")
            }
            expressionStack.append(.i32)
            return nil

        case Op.i64Const:
            guard reader.parseVarInt64() != nil else {
                return parserFail("can't parse 64-bit constant")
            }
            expressionStack.append(.i64)
            return nil

        case Op.f32Const:
            guard reader.parseUInt32() != nil else {
                return parserFail("can't parse 32-bit floating-point constant")
            }
            expressionStack.append(.f32)
            return nil

        case Op.f64Const:
            guard reader.parseUInt64() != nil else {
                return parserFail("can't parse 64-bit floating-point constant")
            }
            expressionStack.append(.f64)
            return nil

        case Op.extSIMD:
            return parseSIMDExpression()

        case Op.getGlobal:
            return parseGetGlobal(client: &client)

        case Op.refNull:
            return parseRefNull(client: &client)

        case Op.refFunc:
            return parseRefFunc(client: &client)

        case Op.i32Add:
            return parseBinaryOp(opName: "I32Add", operandType: .i32)
        case Op.i32Sub:
            return parseBinaryOp(opName: "I32Sub", operandType: .i32)
        case Op.i32Mul:
            return parseBinaryOp(opName: "I32Mul", operandType: .i32)
        case Op.i64Add:
            return parseBinaryOp(opName: "I64Add", operandType: .i64)
        case Op.i64Sub:
            return parseBinaryOp(opName: "I64Sub", operandType: .i64)
        case Op.i64Mul:
            return parseBinaryOp(opName: "I64Mul", operandType: .i64)

        case Op.extGC:
            return parseGCExpression(client: &client)

        case Op.end:
            return parseEnd(client: &client)

        case Op.nop:
            return nil

        default:
            return parseUnsupportedExpression(op: op, client: &client)
        }
    }

    // MARK: - Scalar, Global, Reference, and SIMD Constant Expressions

    private mutating func parseBinaryOp(opName: Swift.String, operandType: JSC.Wasm.WasmType) -> Swift.String? {
        guard let right = expressionStack.popLast() else {
            return parserFail("can't pop empty stack in binary right")
        }
        guard let left = expressionStack.popLast() else {
            return parserFail("can't pop empty stack in binary left")
        }
        guard left.equals(operandType) else {
            return validationFail("\(opName) left value type mismatch")
        }
        guard right.equals(operandType) else {
            return validationFail("\(opName) right value type mismatch")
        }

        expressionStack.append(operandType)
        return nil
    }

    private mutating func parseGetGlobal(client: inout JSC.Wasm.WasmStreamingClientFacade) -> Swift.String? {
        guard let index = reader.parseVarUInt32() else {
            return parserFail("can't get global's index")
        }

        let globalCount = client.globalCount()
        guard index < globalCount else {
            return validationFail("\(index) of unknown global, limit is \(globalCount)")
        }

        guard client.globalIsImmutable(index) else {
            return constExprFail("get_global import kind index \(index) is mutable ")
        }

        expressionStack.append(client.globalType(index))
        return nil
    }

    private mutating func parseRefNull(client: inout JSC.Wasm.WasmStreamingClientFacade) -> Swift.String? {
        guard let heapType = reader.parseVarInt32() else {
            return parserFail("ref.null heaptype must be funcref, externref or type_idx")
        }

        let typeOfNull: JSC.Wasm.WasmType
        if heapType < 0 {
            guard wasmIsValidHeapTypeKind(heapType) else {
                return parserFail("ref.null heaptype must be funcref, externref or type_idx")
            }
            typeOfNull = JSC.Wasm.wasmAbstractRefType(Int8(truncatingIfNeeded: heapType), true)
        } else {
            let typeCount = client.typeCount()
            guard UInt64(heapType) < UInt64(typeCount) else {
                return parserFail("ref.null heaptype must be funcref, externref or type_idx")
            }
            typeOfNull = JSC.Wasm.WasmType(kind: WasmTypeKind.refNull.rawValue, index: client.rttTypeIndex(UInt32(heapType)))
        }

        expressionStack.append(typeOfNull)
        return nil
    }

    private mutating func parseRefFunc(client: inout JSC.Wasm.WasmStreamingClientFacade) -> Swift.String? {
        guard let functionIndex = reader.parseVarUInt32() else {
            return parserFail("can't get index for ref.func")
        }
        guard UInt64(functionIndex) < UInt64(client.functionIndexSpaceSize()) else {
            return parserFail("can't get index for ref.func")
        }

        declaredFunctions.append(functionIndex)
        expressionStack.append(
            JSC.Wasm.WasmType(kind: WasmTypeKind.reference.rawValue, index: client.functionRTTTypeIndex(functionIndex))
        )
        return nil
    }

    private mutating func parseSIMDExpression() -> Swift.String? {
        guard config.hasB3JIT else {
            return parserFail("wasm-simd is not supported")
        }
        guard config.useSIMD else {
            return parserFail("wasm-simd is not enabled")
        }
        guard let extOp = reader.parseVarUInt32() else {
            return parserFail("can't parse wasm extended opcode")
        }

        if extOp == Self.simdV128ConstOp {
            guard reader.parseImmByteArray16() != nil else {
                return parserFail("can't parse 128-bit vector constant")
            }
            expressionStack.append(.v128)
            return nil
        }

        guard extOp < 276 && WasmFunctionParser.simdOpTable[Int(extOp)] != 0 else {
            return parserFail("invalid extended simd op \(extOp)")
        }
        if (0x100...0x113).contains(extOp), !config.useRelaxedSIMD {
            return parserFail("relaxed simd instructions not supported")
        }
        return constExprFail("Invalid instruction for constant expression")
    }

    // MARK: - GC Constant Expressions

    private mutating func parseGCExpression(client: inout JSC.Wasm.WasmStreamingClientFacade) -> Swift.String? {
        guard let extOpRaw = reader.parseVarUInt32() else {
            return parserFail("can't parse extended GC opcode")
        }

        guard let extOp = ExtGCOp(rawValue: extOpRaw) else {
            return parserFail("invalid extended GC op \(extOpRaw)")
        }

        switch extOp {
        case .refI31:
            return parseRefI31(client: &client)
        case .structNew:
            return parseStructNew(client: &client)
        case .structNewDefault:
            return parseStructNewDefault(client: &client)
        case .arrayNew:
            return parseArrayNew(client: &client)
        case .arrayNewDefault:
            return parseArrayNewDefault(client: &client)
        case .arrayNewFixed:
            return parseArrayNewFixed(client: &client)
        case .anyConvertExtern:
            return parseAnyConvertExtern(client: &client)
        case .externConvertAny:
            return parseExternConvertAny(client: &client)
        case .arrayLen:
            guard let arrayref = expressionStack.popLast() else {
                return parserFail("can't pop empty stack in array.len")
            }
            let expectedArrayref = JSC.Wasm.wasmAbstractRefType(WasmTypeKind.arrayref.rawValue, true)
            guard JSC.Wasm.wasmIsSubtype(arrayref, expectedArrayref) else {
                return validationFail("array.len value to type \(formatType(arrayref, client: &client)) expected arrayref")
            }
            return constExprFail("Invalid instruction for constant expression")
        default:
            return constExprFail("Invalid instruction for constant expression")
        }
    }

    private mutating func parseRefI31(client: inout JSC.Wasm.WasmStreamingClientFacade) -> Swift.String? {
        guard let value = expressionStack.popLast() else {
            return parserFail("can't pop empty stack in ref.i31")
        }
        guard value.isI32 else {
            return validationFail("ref.i31 value to type \(formatType(value, client: &client)) expected I32")
        }

        expressionStack.append(JSC.Wasm.wasmAbstractRefType(WasmTypeKind.i31ref.rawValue, false))
        return nil
    }

    private mutating func parseStructTypeIndex(
        operation: Swift.String,
        client: inout JSC.Wasm.WasmStreamingClientFacade
    ) -> Result<UInt32, WasmValidationError> {
        guard let typeIndex = reader.parseVarUInt32() else {
            return .failure(WasmValidationError(parserFail("can't get type index for \(operation)")))
        }
        guard typeIndex < client.typeCount() else {
            return .failure(WasmValidationError(validationFail("\(operation) index \(typeIndex) is out of bound")))
        }
        guard client.rttKind(typeIndex) == .Struct else {
            return .failure(WasmValidationError(validationFail("\(operation): invalid type index \(typeIndex)")))
        }
        return .success(typeIndex)
    }

    private mutating func parseArrayTypeIndex(
        operation: Swift.String,
        client: inout JSC.Wasm.WasmStreamingClientFacade
    ) -> Result<UInt32, WasmValidationError> {
        guard let typeIndex = reader.parseVarUInt32() else {
            return .failure(WasmValidationError(parserFail("can't get type index for \(operation)")))
        }
        guard typeIndex < client.typeCount() else {
            return .failure(WasmValidationError(validationFail("\(operation) index \(typeIndex) is out of bounds")))
        }
        guard client.rttKind(typeIndex) == .Array else {
            return .failure(
                WasmValidationError(validationFail("\(operation) index \(typeIndex) does not reference an array definition"))
            )
        }
        return .success(typeIndex)
    }

    private mutating func parseStructNew(client: inout JSC.Wasm.WasmStreamingClientFacade) -> Swift.String? {
        let typeIndex: UInt32
        switch parseStructTypeIndex(operation: "struct.new", client: &client) {
        case .success(let idx):
            typeIndex = idx
        case .failure(let err):
            return err.message
        }

        let fieldCount = Int(client.structFieldCount(typeIndex))
        guard fieldCount <= expressionStack.count else {
            let detail =
                "struct.new \(typeIndex) requires \(fieldCount) values, "
                + "but the expression stack currently holds \(expressionStack.count) values"
            return parserFail(detail)
        }

        let stackCount = expressionStack.count
        for i in 0..<fieldCount {
            // i < fieldCount <= stackCount, so stackCount - i - 1 and fieldCount - i - 1 cannot underflow.
            let argType = expressionStack[stackCount &- i &- 1]
            let fieldType = client.structFieldUnpackedType(typeIndex, UInt32(fieldCount &- i &- 1))
            guard JSC.Wasm.wasmIsSubtype(argType, fieldType) else {
                let detail =
                    "argument type mismatch in struct.new, got \(formatType(argType, client: &client)), "
                    + "expected \(formatType(fieldType, client: &client))"
                return validationFail(detail)
            }
        }

        expressionStack.removeLast(fieldCount)
        expressionStack.append(JSC.Wasm.WasmType(kind: WasmTypeKind.reference.rawValue, index: client.rttTypeIndex(typeIndex)))
        return nil
    }

    private mutating func parseStructNewDefault(client: inout JSC.Wasm.WasmStreamingClientFacade) -> Swift.String? {
        let typeIndex: UInt32
        switch parseStructTypeIndex(operation: "struct.new_default", client: &client) {
        case .success(let idx):
            typeIndex = idx
        case .failure(let err):
            return err.message
        }

        let fieldCount = client.structFieldCount(typeIndex)
        for i in 0..<fieldCount {
            guard client.structFieldIsDefaultable(typeIndex, i) else {
                let fieldTypeName = client.structFieldUnpackedType(typeIndex, i).kindName
                let detail =
                    "struct.new_default \(typeIndex) requires all fields to be defaultable, "
                    + "but field \(i) has type \(fieldTypeName)"
                return parserFail(detail)
            }
        }

        expressionStack.append(JSC.Wasm.WasmType(kind: WasmTypeKind.reference.rawValue, index: client.rttTypeIndex(typeIndex)))
        return nil
    }

    private mutating func parseArrayNew(client: inout JSC.Wasm.WasmStreamingClientFacade) -> Swift.String? {
        let typeIndex: UInt32
        switch parseArrayTypeIndex(operation: "array.new", client: &client) {
        case .success(let idx):
            typeIndex = idx
        case .failure(let err):
            return err.message
        }

        let unpackedElementType = client.arrayElementUnpackedType(typeIndex)
        guard let size = expressionStack.popLast() else {
            return parserFail("can't pop empty stack in array.new")
        }
        guard let value = expressionStack.popLast() else {
            return parserFail("can't pop empty stack in array.new")
        }
        guard JSC.Wasm.wasmIsSubtype(value, unpackedElementType) else {
            let detail =
                "array.new value to type \(formatType(value, client: &client)) "
                + "expected \(formatType(unpackedElementType, client: &client))"
            return validationFail(detail)
        }
        guard size.isI32 else {
            return validationFail("array.new index to type \(formatType(size, client: &client)) expected I32")
        }

        expressionStack.append(JSC.Wasm.WasmType(kind: WasmTypeKind.reference.rawValue, index: client.rttTypeIndex(typeIndex)))
        return nil
    }

    private mutating func parseArrayNewDefault(client: inout JSC.Wasm.WasmStreamingClientFacade) -> Swift.String? {
        let typeIndex: UInt32
        switch parseArrayTypeIndex(operation: "array.new_default", client: &client) {
        case .success(let idx):
            typeIndex = idx
        case .failure(let err):
            return err.message
        }

        guard client.arrayElementIsDefaultable(typeIndex) else {
            return validationFail(
                "array.new_default index \(typeIndex) does not reference an array definition with a defaultable type"
            )
        }
        guard let size = expressionStack.popLast() else {
            return parserFail("can't pop empty stack in array.new_default")
        }
        guard size.isI32 else {
            return validationFail("array.new_default index to type \(formatType(size, client: &client)) expected I32")
        }

        expressionStack.append(JSC.Wasm.WasmType(kind: WasmTypeKind.reference.rawValue, index: client.rttTypeIndex(typeIndex)))
        return nil
    }

    private mutating func parseArrayNewFixed(client: inout JSC.Wasm.WasmStreamingClientFacade) -> Swift.String? {
        let typeIndex: UInt32
        switch parseArrayTypeIndex(operation: "array.new_fixed", client: &client) {
        case .success(let idx):
            typeIndex = idx
        case .failure(let err):
            return err.message
        }

        let elementType = client.arrayElementUnpackedType(typeIndex)
        guard let argc = reader.parseVarUInt32() else {
            return parserFail("can't get argument count for array.new_fixed")
        }

        guard UInt64(argc) <= UInt64(config.maxArrayNewFixedArgs) else {
            return validationFail("array_new_fixed can take at most \(config.maxArrayNewFixedArgs) operands. Got \(argc)")
        }

        let argCount = Int(argc)
        guard argCount <= expressionStack.count else {
            return validationFail(
                "array_new_fixed: found \(expressionStack.count) operands on stack; expected \(argc) operands"
            )
        }

        let stackCount = expressionStack.count
        for i in 0..<argCount {
            // i < argCount <= stackCount, so stackCount - i - 1 cannot underflow.
            let argType = expressionStack[stackCount &- i &- 1]
            guard JSC.Wasm.wasmIsSubtype(argType, elementType) else {
                let detail =
                    "argument type mismatch in array.new_fixed, got \(formatType(argType, client: &client)), "
                    + "expected a subtype of \(formatType(elementType, client: &client))"
                return validationFail(detail)
            }
        }

        expressionStack.removeLast(argCount)
        expressionStack.append(JSC.Wasm.WasmType(kind: WasmTypeKind.reference.rawValue, index: client.rttTypeIndex(typeIndex)))
        return nil
    }

    private mutating func parseAnyConvertExtern(client: inout JSC.Wasm.WasmStreamingClientFacade) -> Swift.String? {
        guard let reference = expressionStack.popLast() else {
            return parserFail("can't pop empty stack in any.convert_extern")
        }
        let expectedExternref = JSC.Wasm.wasmAbstractRefType(WasmTypeKind.externref.rawValue, true)
        guard JSC.Wasm.wasmIsSubtype(reference, expectedExternref) else {
            let detail =
                "any.convert_extern reference to type \(formatType(reference, client: &client)) "
                + "expected \(formatType(expectedExternref, client: &client))"
            return validationFail(detail)
        }

        expressionStack.append(JSC.Wasm.wasmAbstractRefType(WasmTypeKind.anyref.rawValue, reference.isNullable))
        return nil
    }

    private mutating func parseExternConvertAny(client: inout JSC.Wasm.WasmStreamingClientFacade) -> Swift.String? {
        guard let reference = expressionStack.popLast() else {
            return parserFail("can't pop empty stack in extern.convert_any")
        }
        let expectedAnyref = JSC.Wasm.wasmAbstractRefType(WasmTypeKind.anyref.rawValue, true)
        guard JSC.Wasm.wasmIsSubtype(reference, expectedAnyref) else {
            return validationFail(
                "extern.convert_any reference to type \(formatType(reference, client: &client)) expected Anyref"
            )
        }

        expressionStack.append(JSC.Wasm.wasmAbstractRefType(WasmTypeKind.externref.rawValue, reference.isNullable))
        return nil
    }

    // MARK: - End & Unsupported Opcodes

    private mutating func parseEnd(client: inout JSC.Wasm.WasmStreamingClientFacade) -> Swift.String? {
        let returnCount = expectedType.isVoid ? 0 : 1
        guard returnCount == expressionStack.count else {
            let detail =
                " block with type: \(formatExpectedBlockSignature()) returns: \(returnCount) "
                + "but stack has: \(expressionStack.count) values"
            return validationFail(detail)
        }

        if returnCount == 1 {
            let slotType = expressionStack[0]
            guard JSC.Wasm.wasmIsSubtype(slotType, expectedType) else {
                let detail =
                    "control flow returns with unexpected type. "
                    + "\(formatType(slotType, client: &client)) is not a \(formatType(expectedType, client: &client))"
                return validationFail(detail)
            }
            expressionStack[0] = expectedType
        }

        finished = true
        return nil
    }

    private mutating func parseUnsupportedExpression(
        op: UInt8,
        client: inout JSC.Wasm.WasmStreamingClientFacade
    ) -> Swift.String {
        switch op {
        case Op.block, Op.loop, Op.if, 0x06, 0x1F: // block, loop, if, try, try_table
            let kindName: Swift.String
            switch op {
            case Op.block: kindName = "block"
            case Op.loop: kindName = "loop"
            case Op.if: kindName = "if"
            case 0x06: kindName = "try"
            default: kindName = "try_table"
            }
            if let kindByte = reader.peekInt7(),
                let kind = WasmTypeKind(rawValue: kindByte),
                kind == .void || wasmIsValueType(JSC.Wasm.WasmType(kind: kind.rawValue, index: 0), useSIMD: config.useSIMD)
            {
                // peekInt7 succeeded, so offset < source.count and adding 1 cannot overflow.
                reader.skip(1)
            } else if let blockType = reader.parseVarInt64() {
                if blockType >= 0, UInt64(blockType) >= UInt64(client.typeCount()) {
                    return parserFail("can't get \(kindName)'s signature")
                }
            } else {
                return parserFail("can't get \(kindName)'s signature")
            }
            if op == Op.if {
                guard let cond = expressionStack.popLast() else {
                    return parserFail("can't pop empty stack in if condition")
                }
                if !cond.isI32 {
                    return validationFail("if condition to type \(formatType(cond, client: &client)) expected I32")
                }
            }
            return constExprFail("Invalid instruction for constant expression")

        case 0x05: // else
            return parserFail("can't use else block at the top-level of a function")

        case 0x07, 0x19: // catch, catch_all
            return parserFail("can't use catch block at the top-level of a function")

        case 0x18: // delegate
            return parserFail("can't use delegate at the top-level of a function")

        case 0x08: // throw
            guard reader.parseVarUInt32() != nil else {
                return parserFail("can't get tag index for throw")
            }
            return constExprFail("Invalid instruction for constant expression")

        case 0x09: // rethrow
            guard let target = reader.parseVarUInt32() else {
                return parserFail("can't get br / br_if's target")
            }
            guard target < 1 else {
                return parserFail("rethrow's target \(target) exceeds control stack size 1")
            }
            return validationFail("rethrow doesn't refer to a catch block")

        case 0x0A: // throw_ref
            guard let exnref = expressionStack.popLast() else {
                return parserFail("can't pop empty stack in exception reference")
            }
            let expectedExnref = JSC.Wasm.wasmAbstractRefType(WasmTypeKind.exnref.rawValue, true)
            guard JSC.Wasm.wasmIsSubtype(exnref, expectedExnref) else {
                return validationFail("throw_ref expected an exception reference")
            }
            return constExprFail("Invalid instruction for constant expression")

        case Op.br, Op.brIf:
            guard let target = reader.parseVarUInt32() else {
                return parserFail("can't get br / br_if's target")
            }
            guard target < 1 else {
                return parserFail("br / br_if's target \(target) exceeds control stack size 1")
            }
            if op == Op.brIf {
                guard let cond = expressionStack.popLast() else {
                    return parserFail("can't pop empty stack in br / br_if condition")
                }
                if !cond.isI32 {
                    return validationFail("br / br_if condition to type \(formatType(cond, client: &client)) expected I32")
                }
            }
            return constExprFail("Invalid instruction for constant expression")

        case 0x0E: // br_table
            guard let targetCount = reader.parseVarUInt32() else {
                return parserFail("can't get the number of targets for br_table")
            }
            for _ in 0..<targetCount {
                guard let target = reader.parseVarUInt32() else {
                    return parserFail("can't get target for br_table")
                }
                guard target < 1 else {
                    return parserFail("br_table's target \(target) exceeds control stack size 1")
                }
            }
            guard let defaultTarget = reader.parseVarUInt32() else {
                return parserFail("can't get default target for br_table")
            }
            guard defaultTarget < 1 else {
                return parserFail("br_table's default target \(defaultTarget) exceeds control stack size 1")
            }
            guard expressionStack.popLast() != nil else {
                return parserFail("can't pop empty stack in br_table condition")
            }
            return constExprFail("Invalid instruction for constant expression")

        case 0x10, 0x12: // call, return_call
            guard let functionIndex = reader.parseVarUInt32() else {
                return parserFail("can't get call's function index")
            }
            let functionSpaceSize = client.functionIndexSpaceSize()
            guard UInt64(functionIndex) < UInt64(functionSpaceSize) else {
                return parserFail("function index \(functionIndex) exceeds function index space \(functionSpaceSize)")
            }
            return constExprFail("Invalid instruction for constant expression")

        case 0x11, 0x13: // call_indirect, return_call_indirect
            let tableCount = client.tableCount()
            if tableCount == 0 {
                return parserFail("call_indirect is only valid when a table is defined or imported")
            }
            guard let signatureIndex = reader.parseVarUInt32() else {
                return parserFail("can't get call_indirect's signature index")
            }
            guard let tableIndex = reader.parseVarUInt32() else {
                return parserFail("can't get call_indirect's table index")
            }
            if tableIndex >= tableCount {
                return parserFail("call_indirect's table index \(tableIndex) invalid, limit is \(tableCount)")
            }
            let typeCount = client.typeCount()
            if signatureIndex >= typeCount {
                return parserFail("call_indirect's signature index \(signatureIndex) exceeds known signatures \(typeCount)")
            }
            return constExprFail("Invalid instruction for constant expression")

        case 0x14, 0x15: // call_ref, return_call_ref
            guard let typeIndex = reader.parseVarUInt32() else {
                return parserFail("can't get call_ref's signature index")
            }
            let typeCount = client.typeCount()
            if typeIndex >= typeCount {
                return parserFail("call_ref's type index \(typeIndex) exceeds known signatures \(typeCount)")
            }
            return constExprFail("Invalid instruction for constant expression")

        case 0x1B: // select
            guard expressionStack.popLast() != nil else {
                return parserFail("can't pop empty stack in select condition")
            }
            guard expressionStack.popLast() != nil else {
                return parserFail("can't pop empty stack in select zero")
            }
            guard expressionStack.popLast() != nil else {
                return parserFail("can't pop empty stack in select non-zero")
            }
            return constExprFail("Invalid instruction for constant expression")

        case 0x1C: // annotated select
            guard let size = reader.parseVarUInt32() else {
                return parserFail("select can't parse the size of annotation vector")
            }
            if size != 1 {
                return parserFail("select invalid result arity for")
            }
            guard reader.parseInt7() != nil else {
                return parserFail("select can't parse annotations")
            }
            guard expressionStack.popLast() != nil else {
                return parserFail("can't pop empty stack in select condition")
            }
            guard expressionStack.popLast() != nil else {
                return parserFail("can't pop empty stack in select zero")
            }
            guard expressionStack.popLast() != nil else {
                return parserFail("can't pop empty stack in select non-zero")
            }
            return constExprFail("Invalid instruction for constant expression")

        case Op.getLocal, Op.setLocal, Op.teeLocal:
            guard let index = reader.parseVarUInt32() else {
                return parserFail("can't get index for local")
            }
            return validationFail("attempt to use unknown local \(index), the number of locals is 0")

        case 0x24: // set_global
            guard let index = reader.parseVarUInt32() else {
                return parserFail("can't get global's index")
            }
            let globalCount = client.globalCount()
            guard index < globalCount else {
                return validationFail("\(index) of unknown global, limit is \(globalCount)")
            }
            guard expressionStack.popLast() != nil else {
                return parserFail("can't pop empty stack in set_global value")
            }
            return constExprFail("Invalid instruction for constant expression")

        case Op.tableGet, Op.tableSet:
            guard let tableIndex = reader.parseVarUInt32() else {
                return parserFail("can't parse table index")
            }
            let tableCount = client.tableCount()
            guard tableIndex < tableCount else {
                return validationFail("table index \(tableIndex) is invalid, limit is \(tableCount)")
            }
            if op == Op.tableGet {
                guard expressionStack.popLast() != nil else {
                    return parserFail("can't pop empty stack in table.get")
                }
            } else {
                guard expressionStack.popLast() != nil else {
                    return parserFail("can't pop empty stack in table.set")
                }
                guard expressionStack.popLast() != nil else {
                    return parserFail("can't pop empty stack in table.set")
                }
            }
            return constExprFail("Invalid instruction for constant expression")

        case 0x28...0x35: // load ops
            return validateUnsupportedLoadOrStore(op: op, isLoad: true, client: &client)

        case 0x36...0x3E: // store ops
            return validateUnsupportedLoadOrStore(op: op, isLoad: false, client: &client)

        case 0x3F, 0x40: // memory.size, memory.grow
            let memoryCount = client.moduleCounts().memoryCount
            if memoryCount == 0 {
                return parserFail(
                    op == 0x3F
                        ? "current_memory is only valid if a memory is defined or imported"
                        : "grow_memory is only valid if a memory is defined or imported"
                )
            }
            guard let memoryIndex = reader.parseVarUInt32() else {
                return parserFail("can't get memory index")
            }
            if memoryIndex >= memoryCount {
                return validationFail("memory index \(memoryIndex) is out of range")
            }
            if op == 0x40 {
                let is64 = client.querySlot(.Memory, memoryIndex, 0).flag
                guard let delta = expressionStack.popLast() else {
                    return parserFail(
                        is64
                            ? "expect an i64 argument to grow_memory on the stack"
                            : "expect an i32 argument to grow_memory on the stack"
                    )
                }
                if is64 ? !delta.isI64 : !delta.isI32 {
                    return validationFail(
                        "grow_memory with non-\(is64 ? "i64" : "i32") delta argument has type: \(formatType(delta, client: &client))"
                    )
                }
            }
            return constExprFail("Invalid instruction for constant expression")

        case 0x45, 0x50, 0x67...0x69, 0x79...0x7B, 0x8B...0x91, 0x99...0x9F, 0xA7...0xC4: // unary numeric ops
            guard let value = expressionStack.popLast() else {
                return parserFail("can't pop empty stack in unary")
            }
            let (opName, expectedOperand) = Self.unaryOpSpec(op)
            if !value.equals(expectedOperand) {
                return validationFail("\(opName) value type mismatch")
            }
            return constExprFail("Invalid instruction for constant expression")

        case 0x46...0x4F, 0x51...0x66, 0x6D...0x78, 0x7F...0x8A, 0x92...0x98, 0xA0...0xA6: // binary numeric ops
            guard expressionStack.popLast() != nil else {
                return parserFail("can't pop empty stack in binary right")
            }
            guard expressionStack.popLast() != nil else {
                return parserFail("can't pop empty stack in binary left")
            }
            return constExprFail("Invalid instruction for constant expression")

        case 0xD1: // ref.is_null
            guard let value = expressionStack.popLast() else {
                return parserFail("can't pop empty stack in ref.is_null")
            }
            if !value.isRef {
                return validationFail("ref.is_null to type \(formatType(value, client: &client)) expected a reference type")
            }
            return constExprFail("Invalid instruction for constant expression")

        case 0xD3: // ref.eq
            guard expressionStack.popLast() != nil else {
                return parserFail("can't pop empty stack in ref.eq")
            }
            guard expressionStack.popLast() != nil else {
                return parserFail("can't pop empty stack in ref.eq")
            }
            return constExprFail("Invalid instruction for constant expression")

        case 0xD4: // ref.as_non_null
            guard expressionStack.popLast() != nil else {
                return parserFail("can't pop empty stack in ref.as_non_null")
            }
            return constExprFail("Invalid instruction for constant expression")

        case 0xD5, 0xD6: // br_on_null, br_on_non_null
            guard let target = reader.parseVarUInt32() else {
                return parserFail("can't get br_on_null / br_on_non_null's target")
            }
            guard target < 1 else {
                return parserFail("br_on_null / br_on_non_null's target \(target) exceeds control stack size 1")
            }
            guard expressionStack.popLast() != nil else {
                return parserFail(op == 0xD5 ? "can't pop empty stack in br_on_null" : "can't pop empty stack in br_on_non_null")
            }
            return constExprFail("Invalid instruction for constant expression")

        case 0xFC: // ext1
            guard let extOp = reader.parseVarUInt32() else {
                return parserFail("can't parse 0xfc extended opcode")
            }
            if extOp > 17 && !(19...22).contains(extOp) {
                return parserFail("invalid 0xfc extended op \(extOp)")
            }
            return constExprFail("Invalid instruction for constant expression")

        case 0xFE: // extAtomic
            guard let extOp = reader.parseVarUInt32() else {
                return parserFail("can't parse atomic extended opcode")
            }
            if extOp > 0x4E {
                return parserFail("invalid extended atomic op \(extOp)")
            }
            return constExprFail("Invalid instruction for constant expression")

        case Op.drop:
            guard expressionStack.popLast() != nil else {
                return parserFail("can't pop empty stack in can't drop on empty stack")
            }
            return constExprFail("Invalid instruction for constant expression")

        default:
            return constExprFail("Invalid instruction for constant expression")
        }
    }

    private mutating func validateUnsupportedLoadOrStore(
        op: UInt8,
        isLoad: Bool,
        client: inout JSC.Wasm.WasmStreamingClientFacade
    ) -> Swift.String {
        let memoryCount = client.moduleCounts().memoryCount
        if memoryCount == 0 {
            return validationFail(isLoad ? "load instruction without memory" : "store instruction without memory")
        }
        guard var alignment = reader.parseVarUInt32() else {
            return parserFail(isLoad ? "can't get load alignment" : "can't get store alignment")
        }
        if alignment >= (1 << 7) {
            return parserFail("byte alignment immediate \(alignment) is too large")
        }
        let hasMemoryIndex = (alignment & (1 << 6)) != 0
        alignment &= 0b111111
        var memoryIndex: UInt32 = 0
        if hasMemoryIndex {
            guard let parsedMemIdx = reader.parseVarUInt32() else {
                return parserFail("can't get memory index")
            }
            if parsedMemIdx >= memoryCount {
                return validationFail("memory index \(parsedMemIdx) is out of range")
            }
            memoryIndex = parsedMemIdx
        }
        let naturalLog2 = WasmOpcode.memoryLog2Alignment(op)
        if alignment > naturalLog2 {
            return parserFail(
                "byte alignment \(UInt64(1) &<< alignment) exceeds \(isLoad ? "load" : "store")'s natural alignment \(UInt64(1) &<< naturalLog2)"
            )
        }
        guard let offset = reader.parseVarUInt64() else {
            return parserFail("can't get memory offset")
        }
        let is64 = client.querySlot(.Memory, memoryIndex, 0).flag
        if !is64 && offset > UInt64(UInt32.max) {
            return validationFail("memory offset \(offset) is out of range for an i32 memory")
        }
        let expectedAddr: JSC.Wasm.WasmType = is64 ? .i64 : .i32
        if isLoad {
            guard let pointer = expressionStack.popLast() else {
                return parserFail("can't pop empty stack in load pointer")
            }
            if !pointer.equals(expectedAddr) {
                return validationFail("\(Self.memoryOpName(op)) pointer type mismatch")
            }
        } else {
            guard let value = expressionStack.popLast() else {
                return parserFail("can't pop empty stack in store value")
            }
            guard let pointer = expressionStack.popLast() else {
                return parserFail("can't pop empty stack in store pointer")
            }
            if !pointer.equals(expectedAddr) {
                return validationFail("\(Self.memoryOpName(op)) pointer type mismatch")
            }
            let memoryType = Self.storeMemoryType(op)
            if !value.equals(memoryType) {
                return validationFail("\(Self.memoryOpName(op)) value type mismatch")
            }
        }
        return constExprFail("Invalid instruction for constant expression")
    }

    private static func storeMemoryType(_ op: UInt8) -> JSC.Wasm.WasmType {
        switch op {
        case 0x36, 0x3A, 0x3B: return .i32
        case 0x37, 0x3C, 0x3D, 0x3E: return .i64
        case 0x38: return .f32
        default: return .f64
        }
    }

    private static func memoryOpName(_ op: UInt8) -> Swift.String {
        switch op {
        case 0x28: return "I32LoadMem"
        case 0x29: return "I64LoadMem"
        case 0x2A: return "F32LoadMem"
        case 0x2B: return "F64LoadMem"
        case 0x2C: return "I32Load8SMem"
        case 0x2D: return "I32Load8UMem"
        case 0x2E: return "I32Load16SMem"
        case 0x2F: return "I32Load16UMem"
        case 0x30: return "I64Load8SMem"
        case 0x31: return "I64Load8UMem"
        case 0x32: return "I64Load16SMem"
        case 0x33: return "I64Load16UMem"
        case 0x34: return "I64Load32SMem"
        case 0x35: return "I64Load32UMem"
        case 0x36: return "I32StoreMem"
        case 0x37: return "I64StoreMem"
        case 0x38: return "F32StoreMem"
        case 0x39: return "F64StoreMem"
        case 0x3A: return "I32Store8Mem"
        case 0x3B: return "I32Store16Mem"
        case 0x3C: return "I64Store8Mem"
        case 0x3D: return "I64Store16Mem"
        case 0x3E: return "I64Store32Mem"
        default: return ""
        }
    }

    private static func unaryOpSpec(_ op: UInt8) -> (Swift.String, JSC.Wasm.WasmType) {
        switch op {
        case 0x45: return ("I32Eqz", .i32)
        case 0x50: return ("I64Eqz", .i64)
        case 0x67: return ("I32Clz", .i32)
        case 0x68: return ("I32Ctz", .i32)
        case 0x69: return ("I32Popcnt", .i32)
        case 0x79: return ("I64Clz", .i64)
        case 0x7A: return ("I64Ctz", .i64)
        case 0x7B: return ("I64Popcnt", .i64)
        case 0x8B: return ("F32Abs", .f32)
        case 0x8C: return ("F32Neg", .f32)
        case 0x8D: return ("F32Ceil", .f32)
        case 0x8E: return ("F32Floor", .f32)
        case 0x8F: return ("F32Trunc", .f32)
        case 0x90: return ("F32Nearest", .f32)
        case 0x91: return ("F32Sqrt", .f32)
        case 0x99: return ("F64Abs", .f64)
        case 0x9A: return ("F64Neg", .f64)
        case 0x9B: return ("F64Ceil", .f64)
        case 0x9C: return ("F64Floor", .f64)
        case 0x9D: return ("F64Trunc", .f64)
        case 0x9E: return ("F64Nearest", .f64)
        case 0x9F: return ("F64Sqrt", .f64)
        case 0xA7: return ("I32WrapI64", .i64)
        case 0xA8: return ("I32TruncSF32", .f32)
        case 0xA9: return ("I32TruncUF32", .f32)
        case 0xAA: return ("I32TruncSF64", .f64)
        case 0xAB: return ("I32TruncUF64", .f64)
        case 0xAC: return ("I64ExtendSI32", .i32)
        case 0xAD: return ("I64ExtendUI32", .i32)
        case 0xAE: return ("I64TruncSF32", .f32)
        case 0xAF: return ("I64TruncUF32", .f32)
        case 0xB0: return ("I64TruncSF64", .f64)
        case 0xB1: return ("I64TruncUF64", .f64)
        case 0xB2: return ("F32ConvertSI32", .i32)
        case 0xB3: return ("F32ConvertUI32", .i32)
        case 0xB4: return ("F32ConvertSI64", .i64)
        case 0xB5: return ("F32ConvertUI64", .i64)
        case 0xB6: return ("F32DemoteF64", .f64)
        case 0xB7: return ("F64ConvertSI32", .i32)
        case 0xB8: return ("F64ConvertUI32", .i32)
        case 0xB9: return ("F64ConvertSI64", .i64)
        case 0xBA: return ("F64ConvertUI64", .i64)
        case 0xBB: return ("F64PromoteF32", .f32)
        case 0xBC: return ("I32ReinterpretF32", .f32)
        case 0xBD: return ("I64ReinterpretF64", .f64)
        case 0xBE: return ("F32ReinterpretI32", .i32)
        case 0xBF: return ("F64ReinterpretI64", .i64)
        case 0xC0: return ("I32Extend8S", .i32)
        case 0xC1: return ("I32Extend16S", .i32)
        case 0xC2: return ("I64Extend8S", .i64)
        case 0xC3: return ("I64Extend16S", .i64)
        default: return ("I64Extend32S", .i64)
        }
    }
}

private struct WasmValidationError: Error {
    let message: Swift.String

    init(_ message: Swift.String) {
        self.message = message
    }
}

#endif // _pointerBitWidth(_64)
