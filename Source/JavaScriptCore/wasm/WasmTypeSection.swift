// Copyright (C) 2016-2023, 2026 Apple Inc. All rights reserved.
// Copyright (C) 2018 Yusuke Suzuki <yusukesuzuki@slowstart.org>.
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

// MARK: - Parser-Local Type Representation

private enum ParsedHeapType: Equatable {
    case abstract(WasmTypeKind)
    case external(UInt32)
    case intraGroup(UInt32)
}

private enum ParsedValueType: Equatable {
    case scalar(WasmTypeKind)
    case reference(nullable: Bool, heapType: ParsedHeapType)

    var hasRecursiveReference: Bool {
        if case .reference(_, .intraGroup) = self {
            return true
        }
        return false
    }

    var typeKindForSize: WasmTypeKind {
        switch self {
        case .scalar(let kind):
            kind
        case .reference(let nullable, _):
            nullable ? .refNull : .reference
        }
    }

    func toBoundaryDescriptor() -> JSC.Wasm.WasmParsedValueType {
        switch self {
        case .scalar(let kind):
            JSC.Wasm.WasmParsedValueType(
                refKind: .Scalar,
                typeKind: kind.rawValue,
                isNullable: false,
                index: 0
            )
        case .reference(let nullable, let heapType):
            switch heapType {
            case .abstract(let kind):
                JSC.Wasm.WasmParsedValueType(
                    refKind: .AbstractRef,
                    typeKind: kind.rawValue,
                    isNullable: nullable,
                    index: 0
                )
            case .external(let moduleIndex):
                JSC.Wasm.WasmParsedValueType(
                    refKind: .ExternalRef,
                    typeKind: 0,
                    isNullable: nullable,
                    index: moduleIndex
                )
            case .intraGroup(let projectionIndex):
                JSC.Wasm.WasmParsedValueType(
                    refKind: .IntraGroupRef,
                    typeKind: 0,
                    isNullable: nullable,
                    index: projectionIndex
                )
            }
        }
    }
}

private enum ParsedStorageType: Equatable {
    case value(ParsedValueType)
    case packed(WasmPackedType)

    var hasRecursiveReference: Bool {
        if case .value(let valueType) = self {
            return valueType.hasRecursiveReference
        }
        return false
    }

    var sizeInBytes: UInt32 {
        switch self {
        case .packed(let packedType):
            packedType.sizeInBytes
        case .value(let valueType):
            valueType.typeKindForSize.sizeInBytes
        }
    }
}

private struct ParsedFieldType: Equatable {
    let storageType: ParsedStorageType
    let mutability: UInt8

    var hasRecursiveReference: Bool {
        storageType.hasRecursiveReference
    }

    func toBoundaryDescriptor() -> JSC.Wasm.WasmParsedFieldType {
        switch storageType {
        case .value(let valueType):
            JSC.Wasm.WasmParsedFieldType(
                valueType: valueType.toBoundaryDescriptor(),
                packedType: 0,
                isPacked: false,
                mutability: mutability
            )
        case .packed(let packedType):
            JSC.Wasm.WasmParsedFieldType(
                valueType: JSC.Wasm.WasmParsedValueType(
                    refKind: .Scalar,
                    typeKind: 0,
                    isNullable: false,
                    index: 0
                ),
                packedType: packedType.rawValue,
                isPacked: true,
                mutability: mutability
            )
        }
    }
}

private enum ParsedStructuralType {
    case function(argsStart: Int, argsCount: Int, returnsStart: Int, returnsCount: Int, hasRecursiveReference: Bool)
    case `struct`(fieldsStart: Int, fieldsCount: Int, hasRecursiveReference: Bool)
    case array(element: JSC.Wasm.WasmParsedFieldType, hasRecursiveReference: Bool)

    var hasRecursiveReference: Bool {
        switch self {
        case .function(_, _, _, _, let hasRec):
            hasRec
        case .struct(_, _, let hasRec):
            hasRec
        case .array(_, let hasRec):
            hasRec
        }
    }
}

private enum ParsedSupertypeRef: Equatable {
    case external(UInt32)
    case intraGroup(UInt32)
}

private struct ParsedSubtype {
    let supertype: ParsedSupertypeRef?
    let underlying: ParsedStructuralType
    let isFinal: Bool

    var hasRecursiveReference: Bool {
        if case .intraGroup = supertype {
            return true
        }
        return underlying.hasRecursiveReference
    }
}

private enum ParsedDef {
    case concrete(ParsedStructuralType)
    case subtype(ParsedSubtype)

    var hasRecursiveReference: Bool {
        switch self {
        case .concrete(let structural):
            structural.hasRecursiveReference
        case .subtype(let subtype):
            subtype.hasRecursiveReference
        }
    }

    var isSubtype: Bool {
        if case .subtype = self {
            return true
        }
        return false
    }

    var supertype: ParsedSupertypeRef? {
        if case .subtype(let subtype) = self {
            return subtype.supertype
        }
        return nil
    }

    var underlying: ParsedStructuralType {
        switch self {
        case .concrete(let structural):
            structural
        case .subtype(let subtype):
            subtype.underlying
        }
    }

    var isFinal: Bool {
        switch self {
        case .concrete:
            true
        case .subtype(let subtype):
            subtype.isFinal
        }
    }
}

private struct RecursionGroupScope {
    var inRecursionGroup: Bool = false
    var start: UInt32 = 0
    var end: UInt32 = 0
}

// MARK: - Type Section Entry Point

// Parses the WebAssembly Type section, populating canonical RTT entries via `client`.
// Returns `nil` on success, or the module-relative error message on failure.
internal func parseTypeSection(
    _ reader: inout WasmBinaryReader,
    offsetInSource: Int,
    client: inout JSC.Wasm.WasmStreamingClientFacade
) -> Swift.String? {
    var parser = WasmTypeSectionParser(offsetInSource: offsetInSource)
    return parser.parseType(&reader, client: &client)
}

// MARK: - Type Section Parser

private struct WasmTypeSectionParser: ~Copyable {
    let offsetInSource: Int
    let config: JSC.Wasm.WasmParserConfig
    var recursionGroup = RecursionGroupScope()
    private var fieldPool = UniqueArray<JSC.Wasm.WasmParsedFieldType>()
    private var valuePool = UniqueArray<JSC.Wasm.WasmParsedValueType>()
    private var recGroupDefs = UniqueArray<ParsedDef>()

    init(offsetInSource: Int) {
        self.offsetInSource = offsetInSource
        self.config = JSC.Wasm.wasmParserConfig()
    }

    private func fail(_ reader: borrowing WasmBinaryReader, _ message: Swift.String) -> Swift.String {
        JSC.Wasm.wasmCrashIfFailedValidateEnabled()
        return "WebAssembly.Module doesn't parse at byte \(reader.offset &+ offsetInSource): \(message)"
    }

    private static func formatHexByte(_ value: UInt8) -> Swift.String {
        let hex = Swift.String(value, radix: 16, uppercase: false)
        return value < 0x10 ? "0\(hex)" : hex
    }

    private func formatSubtypeCheckError(
        _ reader: borrowing WasmBinaryReader,
        result: JSC.Wasm.WasmSubtypeCheckResult,
        depthErrorContext: Swift.String
    ) -> Swift.String? {
        switch result {
        case .Ok:
            nil
        case .ExceededDepth:
            fail(reader, "subtype depth for \(depthErrorContext) exceeded the limits of \(config.maxSubtypeDepth)")
        case .FinalSupertype:
            fail(reader, "cannot declare subtype of final supertype")
        case .NotStructuralSubtype:
            fail(reader, "structural type is not a subtype of the specified supertype")
        @unknown default:
            preconditionFailure()
        }
    }

    // MARK: - Top-Level Type Section Driver

    mutating func parseType(
        _ reader: inout WasmBinaryReader,
        client: inout JSC.Wasm.WasmStreamingClientFacade
    ) -> Swift.String? {
        guard let count = reader.parseVarUInt32() else {
            return fail(reader, "can't get Type section's count")
        }
        if UInt64(count) > UInt64(config.maxTypes) {
            return fail(reader, "Type section's count is too big \(count) maximum \(config.maxTypes)")
        }
        guard client.reserveCapacity(.RTTs, count) else {
            return fail(reader, "can't allocate enough memory for Type section's \(count) canonical RTT entries")
        }

        var recursionGroupCount: UInt32 = 0
        var currentTypeCount = client.typeCount()

        for i in 0..<count {
            guard let typeKind = reader.parseInt7() else {
                return fail(reader, "can't get \(i)th Type's type")
            }

            fieldPool.removeAll()
            valuePool.removeAll()

            let savedScope = recursionGroup
            recursionGroup = RecursionGroupScope(
                inRecursionGroup: true,
                start: currentTypeCount,
                end: currentTypeCount &+ 1
            )
            defer { recursionGroup = savedScope }

            let definition: ParsedDef
            switch WasmDefinedTypeKind(rawValue: typeKind) {
            case .func:
                switch parseFunctionType(&reader, position: i, currentTypeCount: currentTypeCount) {
                case .success(let structural):
                    definition = .concrete(structural)
                case .failure(let error):
                    return error.message
                }
            case .struct:
                switch parseStructType(&reader, position: i, currentTypeCount: currentTypeCount, client: &client) {
                case .success(let structural):
                    definition = .concrete(structural)
                case .failure(let error):
                    return error.message
                }
            case .array:
                switch parseArrayType(&reader, position: i, currentTypeCount: currentTypeCount, client: &client) {
                case .success(let structural):
                    definition = .concrete(structural)
                case .failure(let error):
                    return error.message
                }
            case .rec:
                if let error = parseRecursionGroup(&reader, position: i, currentTypeCount: &currentTypeCount, client: &client) {
                    return error
                }
                // recursionGroupCount <= count <= maxTypes, so adding 1 cannot overflow.
                recursionGroupCount &+= 1
                if UInt64(recursionGroupCount) > UInt64(config.maxNumberOfRecursionGroups) {
                    return fail(reader, "number of recursion groups exceeded the limit of \(config.maxNumberOfRecursionGroups)")
                }
                continue
            case .sub, .subfinal:
                let isFinal = WasmDefinedTypeKind(rawValue: typeKind) == .subfinal
                switch parseSubtype(
                    &reader,
                    position: i,
                    currentTypeCount: currentTypeCount,
                    currentGroupMemberCount: 0,
                    isFinal: isFinal,
                    client: &client
                ) {
                case .success(let parsed):
                    definition = parsed
                case .failure(let error):
                    return error.message
                }
            default:
                return fail(reader, "\(i)th Type is non-Func, non-Struct, and non-Array \(typeKind)")
            }

            client.beginRecGroup(1)
            guard appendCandidateRTT(definition, client: &client) else {
                return fail(reader, "can't allocate enough memory for Type section's \(i)th signature")
            }

            let checkResult = client.canonicalizeSingleton(
                definition.isSubtype,
                definition.supertype != nil,
                true
            )
            if checkResult != .Ok,
                let error = formatSubtypeCheckError(reader, result: checkResult, depthErrorContext: "Type section's \(i)th signature")
            {
                return error
            }
            currentTypeCount &+= 1
        }

        return nil
    }

    // MARK: - Recursion Group Parsing & Canonicalization

    private mutating func parseRecursionGroup(
        _ reader: inout WasmBinaryReader,
        position: UInt32,
        currentTypeCount: inout UInt32,
        client: inout JSC.Wasm.WasmStreamingClientFacade
    ) -> Swift.String? {
        guard let typeCount = reader.parseVarUInt32() else {
            return fail(reader, "can't get \(position)th recursion group's type count")
        }
        if UInt64(typeCount) > UInt64(config.maxRecursionGroupCount) {
            return fail(
                reader,
                "number of types for recursion group at position \(position) is too big \(typeCount) maximum \(config.maxRecursionGroupCount)"
            )
        }

        if typeCount == 0 {
            return nil
        }

        let groupStartTypeCount = currentTypeCount
        fieldPool.removeAll()
        valuePool.removeAll()
        recGroupDefs.removeAll()
        recGroupDefs.reserveCapacity(atLeast: Int(typeCount))

        let savedScope = recursionGroup
        recursionGroup = RecursionGroupScope(
            inRecursionGroup: true,
            start: groupStartTypeCount,
            end: groupStartTypeCount &+ typeCount
        )
        defer { recursionGroup = savedScope }

        for i in 0..<typeCount {
            guard let typeKind = reader.parseInt7() else {
                return fail(reader, "can't get recursion group's \(i)th Type's type")
            }

            let definition: ParsedDef
            switch WasmDefinedTypeKind(rawValue: typeKind) {
            case .func:
                switch parseFunctionType(&reader, position: i, currentTypeCount: currentTypeCount) {
                case .success(let structural):
                    definition = .concrete(structural)
                case .failure(let error):
                    return error.message
                }
            case .struct:
                switch parseStructType(&reader, position: i, currentTypeCount: currentTypeCount, client: &client) {
                case .success(let structural):
                    definition = .concrete(structural)
                case .failure(let error):
                    return error.message
                }
            case .array:
                switch parseArrayType(&reader, position: i, currentTypeCount: currentTypeCount, client: &client) {
                case .success(let structural):
                    definition = .concrete(structural)
                case .failure(let error):
                    return error.message
                }
            case .sub, .subfinal:
                let isFinal = WasmDefinedTypeKind(rawValue: typeKind) == .subfinal
                switch parseSubtype(
                    &reader,
                    position: i,
                    currentTypeCount: currentTypeCount,
                    currentGroupMemberCount: UInt32(recGroupDefs.count),
                    isFinal: isFinal,
                    client: &client
                ) {
                case .success(let parsed):
                    definition = parsed
                case .failure(let error):
                    return error.message
                }
            default:
                return fail(reader, "\(i)th Type is non-Func, non-Struct, and non-Array \(typeKind)")
            }

            recGroupDefs.append(definition)
        }

        guard client.reserveCapacity(.GrowRTTs, typeCount) else {
            let suffix = typeCount > 1 ? "s" : ""
            return fail(reader, "can't allocate enough memory for recursion group's \(typeCount) RTT\(suffix)")
        }

        // Singleton fast path for explicit (rec (<single non-recursive type>)).
        if typeCount == 1 && !recGroupDefs[0].hasRecursiveReference {
            let definition = recGroupDefs[0]
            client.beginRecGroup(1)
            guard appendCandidateRTT(definition, client: &client) else {
                return fail(reader, "can't allocate enough memory for recursion group's 0th signature")
            }
            let checkResult = client.canonicalizeSingleton(
                definition.isSubtype,
                definition.supertype != nil,
                false
            )
            if checkResult != .Ok,
                let error = formatSubtypeCheckError(reader, result: checkResult, depthErrorContext: "recursion group's 0th signature")
            {
                return error
            }
            currentTypeCount &+= 1
            return nil
        }

        client.beginRecGroup(typeCount)
        for i in 0..<typeCount {
            guard appendCandidateRTT(recGroupDefs[Int(i)], client: &client) else {
                return fail(reader, "can't allocate enough memory for recursion group's \(i)th signature")
            }
        }

        client.canonicalizeRecGroup()

        for i in 0..<typeCount {
            let definition = recGroupDefs[Int(i)]
            if definition.isSubtype {
                let checkResult = client.validateRecGroupSubtype(i, definition.supertype != nil)
                if checkResult != .Ok,
                    let error = formatSubtypeCheckError(
                        reader,
                        result: checkResult,
                        depthErrorContext: "recursion group's \(i)th signature"
                    )
                {
                    return error
                }
            }
        }

        currentTypeCount &+= typeCount
        return nil
    }

    // MARK: - Structural Type & Subtype Parsers

    private mutating func parseFunctionType(
        _ reader: inout WasmBinaryReader,
        position: UInt32,
        currentTypeCount: UInt32
    ) -> Result<ParsedStructuralType, ParseError> {
        guard let argumentCount = reader.parseVarUInt32() else {
            return .failure(ParseError(fail(reader, "can't get Type's argument count at index \(position)")))
        }
        if UInt64(argumentCount) > UInt64(config.maxFunctionParams) {
            return .failure(
                ParseError(
                    fail(
                        reader,
                        "argument count of Type at index \(position) is too big \(argumentCount) maximum \(config.maxFunctionParams)"
                    )
                )
            )
        }

        let argsStart = valuePool.count
        valuePool.reserveCapacity(atLeast: argsStart + Int(argumentCount))
        var hasRec = false
        for i in 0..<argumentCount {
            guard let argumentType = parseValueType(&reader, currentTypeCount: currentTypeCount) else {
                return .failure(ParseError(fail(reader, "can't get \(i)th argument Type")))
            }
            if argumentType.hasRecursiveReference {
                hasRec = true
            }
            valuePool.append(argumentType.toBoundaryDescriptor())
        }

        guard let returnCount = reader.parseVarUInt32() else {
            return .failure(ParseError(fail(reader, "can't get Type's return count at index \(position)")))
        }
        if UInt64(returnCount) > UInt64(config.maxFunctionReturns) {
            return .failure(
                ParseError(
                    fail(
                        reader,
                        "return count of Type at index \(position) is too big \(returnCount) maximum \(config.maxFunctionReturns)"
                    )
                )
            )
        }

        let returnsStart = valuePool.count
        valuePool.reserveCapacity(atLeast: returnsStart + Int(returnCount))
        for i in 0..<returnCount {
            guard let returnType = parseValueType(&reader, currentTypeCount: currentTypeCount) else {
                return .failure(ParseError(fail(reader, "can't get \(i)th Type's return value")))
            }
            if returnType.hasRecursiveReference {
                hasRec = true
            }
            valuePool.append(returnType.toBoundaryDescriptor())
        }

        return .success(
            .function(
                argsStart: argsStart,
                argsCount: Int(argumentCount),
                returnsStart: returnsStart,
                returnsCount: Int(returnCount),
                hasRecursiveReference: hasRec
            )
        )
    }

    private mutating func parseStructType(
        _ reader: inout WasmBinaryReader,
        position: UInt32,
        currentTypeCount: UInt32,
        client: inout JSC.Wasm.WasmStreamingClientFacade
    ) -> Result<ParsedStructuralType, ParseError> {
        guard let fieldCount = reader.parseVarUInt32() else {
            return .failure(ParseError(fail(reader, "can't get \(position)th struct type's field count")))
        }
        if UInt64(fieldCount) > UInt64(config.maxStructFieldCount) {
            return .failure(
                ParseError(
                    fail(
                        reader,
                        "number of fields for struct type at position \(position) is too big \(fieldCount) maximum \(config.maxStructFieldCount)"
                    )
                )
            )
        }

        let fieldsStart = fieldPool.count
        fieldPool.reserveCapacity(atLeast: fieldsStart + Int(fieldCount))
        var structInstancePayloadSize: UInt32 = 0
        var hasRec = false

        for fieldIndex in 0..<fieldCount {
            guard let fieldType = parseStorageType(&reader, currentTypeCount: currentTypeCount) else {
                return .failure(ParseError(fail(reader, "can't get \(fieldIndex)th field Type")))
            }
            guard let mutabilityByte = reader.parseUInt8() else {
                return .failure(ParseError(fail(reader, "\(position)can't get \(fieldIndex)th field mutability")))
            }
            if mutabilityByte != 0x0 && mutabilityByte != 0x1 {
                return .failure(
                    ParseError(fail(reader, "invalid Field's mutability: 0x\(Self.formatHexByte(mutabilityByte))"))
                )
            }

            if fieldType.hasRecursiveReference {
                hasRec = true
            }
            fieldPool.append(ParsedFieldType(storageType: fieldType, mutability: mutabilityByte).toBoundaryDescriptor())

            let (nextPayloadSize, overflowed) = structInstancePayloadSize.addingReportingOverflow(fieldType.sizeInBytes)
            if overflowed {
                return .failure(ParseError(fail(reader, "struct layout is too big")))
            }
            structInstancePayloadSize = nextPayloadSize
        }

        client.setHasGCObjectTypes()
        return .success(.struct(fieldsStart: fieldsStart, fieldsCount: Int(fieldCount), hasRecursiveReference: hasRec))
    }

    private func parseArrayType(
        _ reader: inout WasmBinaryReader,
        position: UInt32,
        currentTypeCount: UInt32,
        client: inout JSC.Wasm.WasmStreamingClientFacade
    ) -> Result<ParsedStructuralType, ParseError> {
        guard let elementType = parseStorageType(&reader, currentTypeCount: currentTypeCount) else {
            return .failure(ParseError(fail(reader, "can't get array's element Type")))
        }
        guard let mutabilityByte = reader.parseUInt8() else {
            return .failure(ParseError(fail(reader, "\(position)can't get array's mutability")))
        }
        if mutabilityByte != 0x0 && mutabilityByte != 0x1 {
            return .failure(
                ParseError(fail(reader, "invalid array mutability: 0x\(Self.formatHexByte(mutabilityByte))"))
            )
        }

        client.setHasGCObjectTypes()
        let field = ParsedFieldType(storageType: elementType, mutability: mutabilityByte)
        return .success(.array(element: field.toBoundaryDescriptor(), hasRecursiveReference: field.hasRecursiveReference))
    }

    private mutating func parseSubtype(
        _ reader: inout WasmBinaryReader,
        position: UInt32,
        currentTypeCount: UInt32,
        currentGroupMemberCount: UInt32,
        isFinal: Bool,
        client: inout JSC.Wasm.WasmStreamingClientFacade
    ) -> Result<ParsedDef, ParseError> {
        guard let supertypeCount = reader.parseVarUInt32() else {
            return .failure(ParseError(fail(reader, "can't get \(position)th subtype's supertype count")))
        }
        if UInt64(supertypeCount) > UInt64(config.maxSubtypeSupertypeCount) {
            return .failure(
                ParseError(
                    fail(
                        reader,
                        "number of supertypes for subtype at position \(position) is too big \(supertypeCount) maximum \(config.maxSubtypeSupertypeCount)"
                    )
                )
            )
        }

        var supertype: ParsedSupertypeRef?
        if supertypeCount > 0 {
            guard let typeIndex = reader.parseVarUInt32() else {
                return .failure(ParseError(fail(reader, "can't get subtype's supertype index")))
            }
            let validUpperBound = UInt64(currentTypeCount) &+ UInt64(currentGroupMemberCount)
            if UInt64(typeIndex) >= validUpperBound {
                return .failure(ParseError(fail(reader, "supertype index is a forward reference")))
            }
            if typeIndex < currentTypeCount {
                supertype = .external(typeIndex)
            } else {
                // typeIndex >= currentTypeCount is checked above, so subtraction cannot underflow.
                supertype = .intraGroup(typeIndex &- currentTypeCount)
            }
        }

        guard let typeKind = reader.parseInt7() else {
            return .failure(ParseError(fail(reader, "can't get subtype's underlying Type's type")))
        }

        let underlying: ParsedStructuralType
        switch WasmDefinedTypeKind(rawValue: typeKind) {
        case .func:
            switch parseFunctionType(&reader, position: position, currentTypeCount: currentTypeCount) {
            case .success(let structural):
                underlying = structural
            case .failure(let error):
                return .failure(error)
            }
        case .struct:
            switch parseStructType(&reader, position: position, currentTypeCount: currentTypeCount, client: &client) {
            case .success(let structural):
                underlying = structural
            case .failure(let error):
                return .failure(error)
            }
        case .array:
            switch parseArrayType(&reader, position: position, currentTypeCount: currentTypeCount, client: &client) {
            case .success(let structural):
                underlying = structural
            case .failure(let error):
                return .failure(error)
            }
        default:
            return .failure(ParseError(fail(reader, "invalid structural type definition for subtype \(typeKind)")))
        }

        if supertype == nil && isFinal {
            return .success(.concrete(underlying))
        }

        return .success(.subtype(ParsedSubtype(supertype: supertype, underlying: underlying, isFinal: isFinal)))
    }

    // MARK: - Value, Heap, and Storage Type Decoders

    private func parseHeapType(
        _ reader: inout WasmBinaryReader,
        currentTypeCount: UInt32
    ) -> ParsedHeapType? {
        guard let heapType = reader.parseVarInt32() else {
            return nil
        }

        if heapType < 0 {
            guard let byte = Int8(exactly: heapType),
                let kind = WasmTypeKind(rawValue: byte),
                kind.isHeapTypeKind
            else {
                return nil
            }
            return .abstract(kind)
        }

        let index = UInt32(heapType)
        if index < currentTypeCount {
            return .external(index)
        }
        if recursionGroup.inRecursionGroup && index >= recursionGroup.start && index < recursionGroup.end {
            // index >= recursionGroup.start is checked above, so subtraction cannot underflow.
            return .intraGroup(index &- recursionGroup.start)
        }
        return nil
    }

    @inline(always)
    private func parseValueType(
        _ reader: inout WasmBinaryReader,
        currentTypeCount: UInt32
    ) -> ParsedValueType? {
        guard let kind = reader.parseInt7() else {
            return nil
        }
        return parseValueType(firstKind: kind, &reader, currentTypeCount: currentTypeCount)
    }

    private func parseValueType(
        firstKind kind: Int8,
        _ reader: inout WasmBinaryReader,
        currentTypeCount: UInt32
    ) -> ParsedValueType? {
        guard let typeKind = WasmTypeKind(rawValue: kind) else {
            return nil
        }

        if typeKind.isHeapTypeKind {
            return .reference(nullable: true, heapType: .abstract(typeKind))
        }

        if typeKind == .reference || typeKind == .refNull {
            guard let heapType = parseHeapType(&reader, currentTypeCount: currentTypeCount) else {
                return nil
            }
            return .reference(nullable: typeKind == .refNull, heapType: heapType)
        }

        switch typeKind {
        case .i32, .i64, .f32, .f64:
            return .scalar(typeKind)
        case .v128:
            return config.useSIMD ? .scalar(.v128) : nil
        default:
            return nil
        }
    }

    private func parseStorageType(
        _ reader: inout WasmBinaryReader,
        currentTypeCount: UInt32
    ) -> ParsedStorageType? {
        guard let kind = reader.peekInt7() else {
            return nil
        }
        _ = reader.parseInt7()
        if let packedType = WasmPackedType(rawValue: kind) {
            return .packed(packedType)
        }
        return parseValueType(firstKind: kind, &reader, currentTypeCount: currentTypeCount).map(ParsedStorageType.value)
    }

    // MARK: - Candidate RTT Materialization

    private mutating func appendCandidateRTT(
        _ definition: ParsedDef,
        client: inout JSC.Wasm.WasmStreamingClientFacade
    ) -> Bool {
        let superKind: JSC.Wasm.WasmSupertypeKind
        let superIndex: UInt32
        switch definition.supertype {
        case nil:
            superKind = .None
            superIndex = 0
        case .external(let moduleIndex):
            superKind = .External
            superIndex = moduleIndex
        case .intraGroup(let projectionIndex):
            superKind = .IntraGroup
            superIndex = projectionIndex
        }

        let isFinal = definition.isFinal
        switch definition.underlying {
        case .function(let argsStart, let argsCount, let returnsStart, let returnsCount, _):
            let emptyVal: InlineArray<1, JSC.Wasm.WasmParsedValueType> = [
                JSC.Wasm.WasmParsedValueType(refKind: .Scalar, typeKind: 0, isNullable: false, index: 0)
            ]
            if argsCount == 0 {
                let emptyArgs = emptyVal.span.extracting(first: 0)
                if returnsCount == 0 {
                    return client.appendCandidateFunctionRTT(superKind, superIndex, isFinal, emptyArgs, emptyVal.span.extracting(first: 0))
                }
                return client.appendCandidateFunctionRTT(
                    superKind,
                    superIndex,
                    isFinal,
                    emptyArgs,
                    valuePool.span.extracting(returnsStart..<(returnsStart + returnsCount))
                )
            }
            if returnsCount == 0 {
                return client.appendCandidateFunctionRTT(
                    superKind,
                    superIndex,
                    isFinal,
                    valuePool.span.extracting(argsStart..<(argsStart + argsCount)),
                    emptyVal.span.extracting(first: 0)
                )
            }
            return client.appendCandidateFunctionRTT(
                superKind,
                superIndex,
                isFinal,
                valuePool.span.extracting(argsStart..<(argsStart + argsCount)),
                valuePool.span.extracting(returnsStart..<(returnsStart + returnsCount))
            )

        case .struct(let fieldsStart, let fieldsCount, _):
            let emptyField: InlineArray<1, JSC.Wasm.WasmParsedFieldType> = [
                JSC.Wasm.WasmParsedFieldType(
                    valueType: JSC.Wasm.WasmParsedValueType(refKind: .Scalar, typeKind: 0, isNullable: false, index: 0),
                    packedType: 0,
                    isPacked: false,
                    mutability: 0
                )
            ]
            if fieldsCount == 0 {
                return client.appendCandidateStructRTT(superKind, superIndex, isFinal, emptyField.span.extracting(first: 0))
            }
            return client.appendCandidateStructRTT(
                superKind,
                superIndex,
                isFinal,
                fieldPool.span.extracting(fieldsStart..<(fieldsStart + fieldsCount))
            )

        case .array(let element, _):
            return client.appendCandidateArrayRTT(
                superKind,
                superIndex,
                isFinal,
                element
            )
        }
    }
}

private struct ParseError: Error {
    let message: Swift.String

    init(_ message: Swift.String) {
        self.message = message
    }
}

#endif // _pointerBitWidth(_64)
