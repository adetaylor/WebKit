// Copyright (C) 2016-2026 Apple Inc. All rights reserved.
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

import CxxStdlib
internal import JSCSwiftBoundary

// MARK: - WebAssembly Binary Spec Enums

enum WasmDefinedTypeKind: Int8 {
    case `func` = -32
    case `struct` = -33
    case array = -34
    case sub = -48
    case subfinal = -49
    case rec = -50
}

extension JSC.Wasm.WasmType {
    static let void = JSC.Wasm.WasmType(kind: WasmTypeKind.void.rawValue, index: 0)
    static let i32 = JSC.Wasm.WasmType(kind: WasmTypeKind.i32.rawValue, index: 0)
    static let i64 = JSC.Wasm.WasmType(kind: WasmTypeKind.i64.rawValue, index: 0)
    static let f32 = JSC.Wasm.WasmType(kind: WasmTypeKind.f32.rawValue, index: 0)
    static let f64 = JSC.Wasm.WasmType(kind: WasmTypeKind.f64.rawValue, index: 0)
    static let v128 = JSC.Wasm.WasmType(kind: WasmTypeKind.v128.rawValue, index: 0)

    var isVoid: Bool { kind == WasmTypeKind.void.rawValue }
    var isI32: Bool { kind == WasmTypeKind.i32.rawValue }
    var isI64: Bool { kind == WasmTypeKind.i64.rawValue }
    var isV128: Bool { kind == WasmTypeKind.v128.rawValue }
    var isRef: Bool { kind == WasmTypeKind.reference.rawValue || kind == WasmTypeKind.refNull.rawValue }
    var isNullable: Bool { kind == WasmTypeKind.refNull.rawValue }

    var kindName: Swift.String {
        WasmTypeKind(rawValue: kind)?.displayName ?? ""
    }

    func equals(_ other: JSC.Wasm.WasmType) -> Bool {
        kind == other.kind && index == other.index
    }
}

// MARK: - Section Parse Entry Point

struct WasmSectionParseError: Error {
    let message: Swift.String
}

enum WasmSectionParseResult {
    case success(parsedOffset: Int)
    case failure(Swift.String)
}

func parseWasmSection(
    _ section: JSC.Wasm.WasmSection,
    source: Span<UInt8>,
    offsetInSource: Int,
    client: inout JSC.Wasm.WasmStreamingClientFacade
) -> WasmSectionParseResult {
    var parser = WasmSectionParser(source: source, offsetInSource: offsetInSource)
    do {
        switch section {
        case .Type:
            if let error = parseTypeSection(&parser.reader, offsetInSource: offsetInSource, client: &client) {
                return .failure(error)
            }
        case .Import:
            try parser.parseImport(client: &client)
        case .Function:
            try parser.parseFunction(client: &client)
        case .Table:
            try parser.parseTable(client: &client)
        case .Memory:
            try parser.parseMemory(client: &client)
        case .Global:
            try parser.parseGlobal(client: &client)
        case .Export:
            try parser.parseExport(client: &client)
        case .Start:
            try parser.parseStart(client: &client)
        case .Element:
            try parser.parseElement(client: &client)
        case .Code:
            parser.parseCode()
        case .Data:
            try parser.parseData(client: &client)
        case .DataCount:
            try parser.parseDataCount(client: &client)
        case .Exception:
            try parser.parseException(client: &client)
        case .Custom:
            try parser.parseCustom(client: &client)
        case .Begin:
            preconditionFailure()
        @unknown default:
            preconditionFailure()
        }
    } catch {
        return .failure(error.message)
    }

    return .success(parsedOffset: parser.reader.offset)
}

// MARK: - Shared Type-Parsing Helpers

@inline(never)
func wasmSectionFail(at offset: Int, offsetInSource: Int, _ message: Swift.String) -> WasmSectionParseError {
    JSC.Wasm.wasmCrashIfFailedValidateEnabled()
    // offset + offsetInSource <= maxModuleSize (1 GiB).
    return WasmSectionParseError(message: "WebAssembly.Module doesn't parse at byte \(offset &+ offsetInSource): \(message)")
}

private func parseWasmHeapType(
    reader: inout WasmBinaryReader,
    client: inout JSC.Wasm.WasmStreamingClientFacade
) -> Int32? {
    guard let heapType = reader.parseVarInt32() else {
        return nil
    }

    if heapType < 0 {
        return wasmIsValidHeapTypeKind(heapType) ? heapType : nil
    }

    let index = UInt32(heapType)
    guard index < client.typeCount() else {
        return nil
    }
    return heapType
}

private func parseWasmValueType(
    reader: inout WasmBinaryReader,
    client: inout JSC.Wasm.WasmStreamingClientFacade
) -> JSC.Wasm.WasmType? {
    guard let kindByte = reader.parseInt7(),
        let typeKind = WasmTypeKind(rawValue: kindByte)
    else {
        return nil
    }

    let type: JSC.Wasm.WasmType
    if typeKind.isHeapTypeKind {
        type = JSC.Wasm.wasmAbstractRefType(typeKind.rawValue, true)
    } else if typeKind == .reference || typeKind == .refNull {
        guard let heapType = parseWasmHeapType(reader: &reader, client: &client) else {
            return nil
        }
        let isNullable = typeKind == .refNull
        if heapType < 0 {
            type = JSC.Wasm.wasmAbstractRefType(Int8(truncatingIfNeeded: heapType), isNullable)
        } else {
            let typeIndex = client.rttTypeIndex(UInt32(heapType))
            type = JSC.Wasm.WasmType(kind: typeKind.rawValue, index: typeIndex)
        }
    } else {
        type = JSC.Wasm.WasmType(kind: typeKind.rawValue, index: 0)
    }

    guard wasmIsValueType(type, useSIMD: type.kind == WasmTypeKind.v128.rawValue ? JSC.Wasm.wasmParserConfig().useSIMD : false) else {
        return nil
    }
    return type
}

private func parseWasmRefType(
    reader: inout WasmBinaryReader,
    client: inout JSC.Wasm.WasmStreamingClientFacade
) -> JSC.Wasm.WasmType? {
    guard let type = parseWasmValueType(reader: &reader, client: &client), type.isRef else {
        return nil
    }
    return type
}

// MARK: - WasmSectionParser

struct WasmSectionParser: ~Escapable {
    private enum LimitsType {
        case memory
        case table
    }

    private struct ResizableLimits {
        var initial: UInt64
        var maximum: UInt64?
        var isShared: Bool
        var is64Bit: Bool
    }

    private struct InitExprResult {
        var opcode: UInt8
        var isExtendedConstantExpression: Bool
        var bitsOrImportNumber: UInt64
        var vectorLow: UInt64
        var vectorHigh: UInt64
        var resultType: JSC.Wasm.WasmType
    }

    private enum Opcode {
        static let end: UInt8 = 0x0B
        static let getGlobal: UInt8 = 0x23
        static let i32Const: UInt8 = 0x41
        static let i64Const: UInt8 = 0x42
        static let f32Const: UInt8 = 0x43
        static let f64Const: UInt8 = 0x44
        static let refNull: UInt8 = 0xD0
        static let refFunc: UInt8 = 0xD2
        static let extGC: UInt8 = 0xFB
        static let extSIMD: UInt8 = 0xFD
        static let simdV128Const: UInt8 = 12
    }

    var reader: WasmBinaryReader
    let offsetInSource: Int
    let config: JSC.Wasm.WasmParserConfig

    @_lifetime(copy source)
    init(source: Span<UInt8>, offsetInSource: Int) {
        self.reader = WasmBinaryReader(source: source)
        self.offsetInSource = offsetInSource
        self.config = JSC.Wasm.wasmParserConfig()
    }

    // MARK: - Import Section

    mutating func parseImport(client: inout JSC.Wasm.WasmStreamingClientFacade) throws(WasmSectionParseError) {
        guard let importCount = reader.parseVarUInt32() else {
            throw fail("can't get Import section's count")
        }
        guard UInt64(importCount) <= UInt64(config.maxImports) else {
            throw fail("Import section's count is too big \(importCount) maximum \(config.maxImports)")
        }

        // FIXME this over-allocates when we fix the FIXMEs below.
        guard client.reserveCapacity(.Globals, importCount) else {
            throw fail("can't allocate enough memory for \(importCount) globals")
        }
        guard client.reserveCapacity(.Imports, importCount) else {
            throw fail("can't allocate enough memory for \(importCount) imports")
        }
        guard client.reserveCapacity(.ImportFunctionSignatures, importCount) else {
            throw fail("can't allocate enough memory for \(importCount) import function signatures")
        }
        guard client.reserveCapacity(.ImportExceptionSignatures, importCount) else {
            throw fail("can't allocate enough memory for \(importCount) import exception signatures")
        }

        let initialCounts = client.moduleCounts()
        let typeCount = initialCounts.typeCount
        var tableCount = initialCounts.tableCount
        var memoryCount = initialCounts.memoryCount
        var globalCount = initialCounts.globalCount

        for importNumber in 0..<importCount {
            guard let moduleLen = reader.parseVarUInt32() else {
                throw fail("can't get \(importNumber)th Import's module name length")
            }
            guard let moduleRange = reader.consumeUTF8Range(moduleLen) else {
                throw fail("can't get \(importNumber)th Import's module name of length \(moduleLen)")
            }
            let moduleSpan = reader.source.extracting(moduleRange)

            guard let fieldLen = reader.parseVarUInt32() else {
                throw fail("can't get \(importNumber)th Import's field name length in module '\(decodeUTF8(moduleSpan))'")
            }
            guard let fieldRange = reader.consumeUTF8Range(fieldLen) else {
                throw fail("can't get \(importNumber)th Import's field name of length \(moduleLen) in module '\(decodeUTF8(moduleSpan))'")
            }
            let fieldSpan = reader.source.extracting(fieldRange)

            guard let kindRaw = reader.parseExternalKind(), let kind = JSC.Wasm.WasmExternalKind(rawValue: kindRaw) else {
                throw fail(
                    "can't get \(importNumber)th Import's kind in module '\(decodeUTF8(moduleSpan))' field '\(decodeUTF8(fieldSpan))'"
                )
            }

            let kindIndex: UInt32
            switch kind {
            case .Function:
                guard let functionTypeIndex = reader.parseVarUInt32() else {
                    throw fail(
                        "can't get \(importNumber)th Import's function signature in module '\(decodeUTF8(moduleSpan))' field '\(decodeUTF8(fieldSpan))'"
                    )
                }
                guard functionTypeIndex < typeCount else {
                    throw fail(
                        "invalid function signature for \(importNumber)th Import, \(functionTypeIndex) is out of range of \(typeCount) in module '\(decodeUTF8(moduleSpan))' field '\(decodeUTF8(fieldSpan))'"
                    )
                }
                guard client.rttKind(functionTypeIndex) == .Function else {
                    throw fail("\(importNumber)th Function type \(functionTypeIndex) doesn't have a function signature")
                }
                kindIndex = client.appendImportFunctionSignature(functionTypeIndex)

            case .Table:
                kindIndex = tableCount
                try parseTableHelper(isImport: true, client: &client)
                tableCount &+= 1

            case .Memory:
                kindIndex = memoryCount
                try parseMemoryHelper(isImport: true, client: &client)
                memoryCount &+= 1

            case .Global:
                let globalType = try parseGlobalType(client: &client)
                // Only mutable globals need floating bindings.
                kindIndex = client.appendImportedGlobal(globalType.type, globalType.isMutable)
                globalCount &+= 1

            case .Exception:
                guard let tagType = reader.parseUInt8() else {
                    throw fail("can't get \(importNumber)th Import exception's tag type")
                }
                guard tagType == 0 else {
                    throw fail("\(importNumber)th Import exception has tag type \(tagType) but the only supported tag type is 0")
                }

                guard let exceptionSignatureIndex = reader.parseVarUInt32() else {
                    throw fail(
                        "can't get \(importNumber)th Import's exception signature in module '\(decodeUTF8(moduleSpan))' field '\(decodeUTF8(fieldSpan))'"
                    )
                }
                guard exceptionSignatureIndex < typeCount else {
                    throw fail(
                        "invalid exception signature for \(importNumber)th Import, \(exceptionSignatureIndex) is out of range of \(typeCount) in module '\(decodeUTF8(moduleSpan))' field '\(decodeUTF8(fieldSpan))'"
                    )
                }
                let q = client.queryType(exceptionSignatureIndex, false)
                guard q.kind == .Function else {
                    throw fail("\(importNumber)th Exception type \(exceptionSignatureIndex) doesn't have a function signature")
                }
                guard q.returnsVoid else {
                    throw fail("\(importNumber)th Exception type cannot have a non-void return type \(exceptionSignatureIndex)")
                }
                kindIndex = client.appendImportExceptionSignature(exceptionSignatureIndex)

            @unknown default:
                preconditionFailure()
            }

            withNonNullCxxSpan(moduleSpan) { moduleArg in
                withNonNullCxxSpan(fieldSpan) { fieldArg in
                    client.appendImport(moduleArg, fieldArg, kind, kindIndex)
                }
            }
        }

        client.setFirstInternalGlobal(globalCount)
    }

    // MARK: - Function Section

    @inline(never)
    private func flushInternalFunctions(
        typeNumbers: borrowing UniqueArray<UInt32>,
        loopStartOffset: Int,
        client: inout JSC.Wasm.WasmStreamingClientFacade
    ) throws(WasmSectionParseError) {
        guard !typeNumbers.isEmpty else { return }
        let failedIdx = client.appendInternalFunctions(typeNumbers.span)
        if failedIdx != UInt32.max {
            var offsetReader = WasmBinaryReader(source: reader.source, offset: loopStartOffset)
            for _ in 0...failedIdx {
                _ = offsetReader.parseVarUInt32()
            }
            throw wasmSectionFail(
                at: offsetReader.offset,
                offsetInSource: offsetInSource,
                "\(failedIdx)th Function type \(typeNumbers[Int(failedIdx)]) doesn't have a function signature"
            )
        }
    }

    mutating func parseFunction(client: inout JSC.Wasm.WasmStreamingClientFacade) throws(WasmSectionParseError) {
        guard let count = reader.parseVarUInt32() else {
            throw fail("can't get Function section's count")
        }
        guard UInt64(count) <= UInt64(config.maxFunctions) else {
            throw fail("Function section's count is too big \(count) maximum \(config.maxFunctions)")
        }

        guard client.reserveCapacity(.InternalFunctionSignatures, count) else {
            throw fail("can't allocate enough memory for \(count) Function signatures")
        }
        guard client.reserveCapacity(.Functions, count) else {
            throw fail("can't allocate enough memory for \(count)Function locations")
        }

        let typeCount = client.typeCount()
        let loopStartOffset = reader.offset
        var typeNumbers = UniqueArray<UInt32>()
        typeNumbers.reserveCapacity(Int(count))
        for i in 0..<count {
            guard let typeNumber = reader.parseVarUInt32() else {
                try flushInternalFunctions(typeNumbers: typeNumbers, loopStartOffset: loopStartOffset, client: &client)
                throw fail("can't get \(i)th Function's type number")
            }
            guard typeNumber < typeCount else {
                try flushInternalFunctions(typeNumbers: typeNumbers, loopStartOffset: loopStartOffset, client: &client)
                throw fail("\(i)th Function type number is invalid \(typeNumber)")
            }
            typeNumbers.append(typeNumber)
        }

        if !typeNumbers.isEmpty {
            try flushInternalFunctions(typeNumbers: typeNumbers, loopStartOffset: loopStartOffset, client: &client)
        }
    }

    // MARK: - Table Section

    mutating func parseTable(client: inout JSC.Wasm.WasmStreamingClientFacade) throws(WasmSectionParseError) {
        guard let count = reader.parseVarUInt32() else {
            throw fail("can't get Table's count")
        }

        for _ in 0..<count {
            try parseTableHelper(isImport: false, client: &client)
        }
    }

    private mutating func parseTableHelper(isImport: Bool, client: inout JSC.Wasm.WasmStreamingClientFacade) throws(WasmSectionParseError) {
        let tableCount = client.tableCount()
        guard tableCount < config.maxTables else {
            throw fail("Table count of \(tableCount) is too big, maximum \(config.maxTables)")
        }

        var hasInitExpr = false
        var tableInitType = JSC.Wasm.WasmTableInitType.Default
        var initialBitsOrImportNumber: UInt64 = 0

        guard let firstByte = reader.peekInt7() else {
            throw fail("can't parse Table information")
        }
        if !isImport && firstByte == WasmTypeKind.void.rawValue {
            hasInitExpr = true
            // peekInt7() succeeded, so offset < source.count.
            reader.skip(1)
            guard let reservedByte = reader.parseUInt8(), reservedByte == 0 else {
                throw fail("can't parse explicitly initialized Table's reserved byte")
            }
        }

        guard let type = parseWasmValueType(reader: &reader, client: &client) else {
            throw fail("can't parse Table type")
        }
        guard type.isRef else {
            throw fail("Table type should be a ref type, got \(wasmTypeDescription(type))")
        }
        if !hasInitExpr && !isImport {
            guard wasmIsDefaultableType(type) else {
                throw fail("Table's type must be defaultable")
            }
        }

        let limits = try parseResizableLimits(limitType: .table)
        assert(!limits.isShared)
        assert(limits.maximum.map { $0 >= limits.initial } ?? true)

        if hasInitExpr {
            let initResult = try parseInitExpr(expectedType: type, client: &client)
            guard JSC.Wasm.wasmIsSubtype(initResult.resultType, type) else {
                throw fail("Table init_expr opcode of type \(initResult.resultType.kindName) doesn't match table's type \(type.kindName)")
            }

            initialBitsOrImportNumber = initResult.bitsOrImportNumber
            if initResult.isExtendedConstantExpression {
                tableInitType = .FromExtendedExpression
            } else if initResult.opcode == Opcode.getGlobal {
                tableInitType = .FromGlobalImport
            } else if initResult.opcode == Opcode.refFunc {
                tableInitType = .FromRefFunc
            } else if initResult.opcode == Opcode.refNull {
                tableInitType = .FromRefNull
            } else {
                preconditionFailure()
            }
        }

        client.appendTable(
            limits.initial,
            limits.maximum != nil,
            limits.maximum ?? 0,
            isImport,
            type,
            tableInitType,
            initialBitsOrImportNumber,
            limits.is64Bit
        )
    }

    // MARK: - Memory Section

    mutating func parseMemory(client: inout JSC.Wasm.WasmStreamingClientFacade) throws(WasmSectionParseError) {
        guard let count = reader.parseVarUInt32() else {
            throw fail("can't parse Memory section's count")
        }

        if count == 0 {
            return
        }

        if !config.useMultiMemory && count != 1 {
            throw fail("Memory section has more than one memory, WebAssembly currently only allows zero or one")
        }

        for _ in 0..<count {
            try parseMemoryHelper(isImport: false, client: &client)
        }
    }

    private mutating func parseMemoryHelper(isImport: Bool, client: inout JSC.Wasm.WasmStreamingClientFacade) throws(WasmSectionParseError)
    {
        // This test is here in order to handle the case of a single imported memory and a single specified memory
        // in its own section, which is legal iff multimemory is enabled
        let memoryCount = client.memoryCount()
        if !config.useMultiMemory && memoryCount != 0 {
            throw fail("there can at most be one Memory section for now")
        }

        guard UInt64(memoryCount) < UInt64(config.maxMemories) else {
            throw fail("there can be at most \(config.maxMemories) memories")
        }

        let limits = try parseResizableLimits(limitType: .memory)
        assert(limits.maximum.map { $0 >= limits.initial } ?? true)

        let maxDeclarablePageCount = limits.is64Bit ? config.maxDeclarablePages64 : config.maxDeclarablePages32
        guard limits.initial <= maxDeclarablePageCount else {
            throw fail("Memory's initial page count of \(limits.initial) is invalid")
        }
        if let maximum = limits.maximum {
            guard maximum <= maxDeclarablePageCount else {
                throw fail("Memory's maximum page count of \(maximum) is invalid")
            }
        }

        client.appendMemory(
            limits.initial,
            limits.maximum != nil,
            limits.maximum ?? 0,
            limits.isShared,
            isImport,
            limits.is64Bit
        )
    }

    // MARK: - Global Section

    mutating func parseGlobal(client: inout JSC.Wasm.WasmStreamingClientFacade) throws(WasmSectionParseError) {
        guard let globalCount = reader.parseVarUInt32() else {
            throw fail("can't get Global section's count")
        }
        guard UInt64(globalCount) <= UInt64(config.maxGlobals) else {
            throw fail("Global section's count is too big \(globalCount) maximum \(config.maxGlobals)")
        }

        let firstInternalGlobal = client.firstInternalGlobal()
        // globalCount <= maxGlobals (1,000,000) and firstInternalGlobal <= maxImports (1,000,000).
        let totalGlobals = Int(globalCount) &+ Int(firstInternalGlobal)
        assert(firstInternalGlobal == client.globalCount())
        guard client.reserveCapacity(.GrowGlobals, globalCount) else {
            throw fail("can't allocate memory for \(totalGlobals) globals")
        }

        for _ in 0..<globalCount {
            let parsedGlobalType = try parseGlobalType(client: &client)
            let initResult = try parseInitExpr(expectedType: parsedGlobalType.type, client: &client)

            let initializationType: JSC.Wasm.WasmGlobalInitType
            if initResult.isExtendedConstantExpression {
                initializationType = .FromExtendedExpression
            } else if initResult.opcode == Opcode.getGlobal {
                initializationType = .FromGlobalImport
            } else if initResult.opcode == Opcode.refFunc {
                initializationType = .FromRefFunc
            } else {
                initializationType = .FromExpression
            }

            guard JSC.Wasm.wasmIsSubtype(initResult.resultType, parsedGlobalType.type) else {
                throw fail(
                    "Global init_expr opcode of type \(initResult.resultType.kindName) doesn't match global's type \(parsedGlobalType.type.kindName)"
                )
            }

            let isVector = initResult.opcode == Opcode.extSIMD && !initResult.isExtendedConstantExpression
            if isVector {
                precondition(initResult.resultType.isV128)
            }
            client.appendDefinedGlobal(
                parsedGlobalType.type,
                parsedGlobalType.isMutable,
                initializationType,
                isVector,
                isVector ? initResult.vectorLow : initResult.bitsOrImportNumber,
                isVector ? initResult.vectorHigh : 0
            )

            if initializationType == .FromRefFunc {
                client.addDeclaredFunction(UInt32(truncatingIfNeeded: initResult.bitsOrImportNumber))
            }
        }
    }

    // MARK: - Export Section

    mutating func parseExport(client: inout JSC.Wasm.WasmStreamingClientFacade) throws(WasmSectionParseError) {
        guard let exportCount = reader.parseVarUInt32() else {
            throw fail("can't get Export section's count")
        }
        guard UInt64(exportCount) <= UInt64(config.maxExports) else {
            throw fail("Export section's count is too big \(exportCount) maximum \(config.maxExports)")
        }

        guard client.reserveCapacity(.Exports, exportCount) else {
            throw fail("can't allocate enough memory for \(exportCount) exports")
        }

        if exportCount == 0 {
            return
        }

        // Hash raw UTF-8 code units rather than Swift.String so canonically equivalent Unicode sequences remain distinct.
        struct ExportNameSlot {
            var offset: UInt32
            var length: UInt32
            var hash: UInt64
        }
        var tableCap = 16
        let minCap = max(16, Int(exportCount) &* 2)
        while tableCap < minCap {
            tableCap &<<= 1
        }
        let tableMask = tableCap &- 1
        var exportTable = [ExportNameSlot](repeating: ExportNameSlot(offset: UInt32.max, length: 0, hash: 0), count: tableCap)

        let counts = client.moduleCounts()
        let functionIndexSpaceSize = counts.functionIndexSpaceSize
        let tableCount = counts.tableCount
        let memoryCount = counts.memoryCount
        let globalCount = counts.globalCount
        let exceptionIndexSpaceSize = counts.exceptionIndexSpaceSize

        for exportNumber in 0..<exportCount {
            guard let fieldLen = reader.parseVarUInt32() else {
                throw fail("can't get \(exportNumber)th Export's field name length")
            }
            guard let fieldRange = reader.consumeUTF8Range(fieldLen) else {
                throw fail("can't get \(exportNumber)th Export's field name of length \(fieldLen)")
            }
            let fieldSpan = reader.source.extracting(fieldRange)

            var hash: UInt64 = 0xcbf2_9ce4_8422_2325
            for idx in 0..<fieldSpan.count {
                hash ^= UInt64(fieldSpan[idx])
                hash &*= 0x0000_0100_0000_01b3
            }
            var slotIdx = Int(truncatingIfNeeded: hash) & tableMask
            while true {
                let existing = exportTable[slotIdx]
                if existing.offset == UInt32.max {
                    exportTable[slotIdx] = ExportNameSlot(offset: UInt32(fieldRange.lowerBound), length: fieldLen, hash: hash)
                    break
                }
                if existing.hash == hash && existing.length == fieldLen {
                    let existingStart = Int(existing.offset)
                    var same = true
                    for idx in 0..<Int(fieldLen) where reader.source[existingStart &+ idx] != fieldSpan[idx] {
                        same = false
                        break
                    }
                    if same {
                        throw fail("duplicate export: '\(decodeUTF8(fieldSpan))'")
                    }
                }
                slotIdx = (slotIdx &+ 1) & tableMask
            }

            guard let kindRaw = reader.parseExternalKind(), let kind = JSC.Wasm.WasmExternalKind(rawValue: kindRaw) else {
                throw fail("can't get \(exportNumber)th Export's kind, named '\(decodeUTF8(fieldSpan))'")
            }
            guard let kindIndex = reader.parseVarUInt32() else {
                throw fail("can't get \(exportNumber)th Export's kind index, named '\(decodeUTF8(fieldSpan))'")
            }

            switch kind {
            case .Function:
                guard UInt64(kindIndex) < UInt64(functionIndexSpaceSize) else {
                    throw fail(
                        "\(exportNumber)th Export has invalid function number \(kindIndex) it exceeds the function index space \(functionIndexSpaceSize), named '\(decodeUTF8(fieldSpan))'"
                    )
                }
                client.addDeclaredFunction(kindIndex)

            case .Table:
                guard kindIndex < tableCount else {
                    throw fail("can't export Table \(kindIndex) there are \(tableCount) Tables")
                }

            case .Memory:
                guard kindIndex < memoryCount else {
                    throw fail("can't export Memory \(kindIndex) there are \(memoryCount) Memories")
                }

            case .Global:
                guard kindIndex < globalCount else {
                    throw fail(
                        "\(exportNumber)th Export has invalid global number \(kindIndex) it exceeds the globals count \(globalCount), named '\(decodeUTF8(fieldSpan))'"
                    )
                }
                // Only mutable globals need floating bindings.
                client.markGlobalPortableIfMutable(kindIndex)

            case .Exception:
                guard UInt64(kindIndex) < UInt64(exceptionIndexSpaceSize) else {
                    throw fail(
                        "\(exportNumber)th Export has invalid exception number \(kindIndex) it exceeds the exception index space \(exceptionIndexSpaceSize), named '\(decodeUTF8(fieldSpan))'"
                    )
                }
                client.addDeclaredException(kindIndex)

            @unknown default:
                preconditionFailure()
            }

            withNonNullCxxSpan(fieldSpan) { fieldArg in
                client.appendExport(fieldArg, kind, kindIndex)
            }
        }
    }

    // MARK: - Start Section

    mutating func parseStart(client: inout JSC.Wasm.WasmStreamingClientFacade) throws(WasmSectionParseError) {
        guard let startFunctionIndex = reader.parseVarUInt32() else {
            throw fail("can't get Start index")
        }
        let functionIndexSpaceSize = client.functionIndexSpaceSize()
        guard UInt64(startFunctionIndex) < UInt64(functionIndexSpaceSize) else {
            throw fail("Start index \(startFunctionIndex) exceeds function index space \(functionIndexSpaceSize)")
        }
        guard client.functionRTTKind(startFunctionIndex) == .Function else {
            throw fail("Start function index \(startFunctionIndex) is not a function")
        }
        guard client.functionRTTArgumentCount(startFunctionIndex) == 0 else {
            throw fail("Start function can't have arguments")
        }
        guard client.functionRTTReturnsVoid(startFunctionIndex) else {
            throw fail("Start function can't return a value")
        }

        client.setStartFunctionIndexSpace(startFunctionIndex)
    }

    // MARK: - Element Section

    mutating func parseElement(client: inout JSC.Wasm.WasmStreamingClientFacade) throws(WasmSectionParseError) {
        guard let elementCount = reader.parseVarUInt32() else {
            throw fail("can't get Element section's count")
        }
        guard UInt64(elementCount) <= UInt64(config.maxTableEntries) else {
            throw fail("Element section's count is too big \(elementCount) maximum \(config.maxTableEntries)")
        }

        guard client.reserveCapacity(.Elements, elementCount) else {
            throw fail("can't allocate memory for \(elementCount) Elements")
        }

        let nonNullFuncref = JSC.Wasm.wasmAbstractRefType(WasmTypeKind.funcref.rawValue, false)
        let funcref = JSC.Wasm.wasmAbstractRefType(WasmTypeKind.funcref.rawValue, true)

        for elementNum in 0..<elementCount {
            guard let elementFlags = reader.parseVarUInt32() else {
                throw fail("can't get \(elementNum)th Element reserved byte, which should be element flags")
            }

            switch elementFlags {
            case 0x00:
                try validateElementTableIdx(0, type: nonNullFuncref, client: &client)
                let initExpr = try parseElementOffsetInitExpr(tableIndex: 0, client: &client)
                let indexCount = try parseIndexCountForElementSection(elementNum: elementNum)
                try parseAndAppendIndexElement(
                    kind: .Active,
                    elementType: nonNullFuncref,
                    tableIndex: 0,
                    initExpr: initExpr,
                    indexCount: indexCount,
                    elementNum: elementNum,
                    client: &client
                )

            case 0x01:
                try parseElementKind()
                let indexCount = try parseIndexCountForElementSection(elementNum: elementNum)
                try parseAndAppendIndexElement(
                    kind: .Passive,
                    elementType: nonNullFuncref,
                    tableIndex: nil,
                    initExpr: nil,
                    indexCount: indexCount,
                    elementNum: elementNum,
                    client: &client
                )

            case 0x02:
                guard let tableIndex = reader.parseVarUInt32() else {
                    throw fail("can't get \(elementNum)th Element table index")
                }
                try validateElementTableIdx(tableIndex, type: nonNullFuncref, client: &client)
                let initExpr = try parseElementOffsetInitExpr(tableIndex: tableIndex, client: &client)
                try parseElementKind()
                let indexCount = try parseIndexCountForElementSection(elementNum: elementNum)
                try parseAndAppendIndexElement(
                    kind: .Active,
                    elementType: nonNullFuncref,
                    tableIndex: tableIndex,
                    initExpr: initExpr,
                    indexCount: indexCount,
                    elementNum: elementNum,
                    client: &client
                )

            case 0x03:
                try parseElementKind()
                let indexCount = try parseIndexCountForElementSection(elementNum: elementNum)
                try parseAndAppendIndexElement(
                    kind: .Declared,
                    elementType: nonNullFuncref,
                    tableIndex: nil,
                    initExpr: nil,
                    indexCount: indexCount,
                    elementNum: elementNum,
                    client: &client
                )

            case 0x04:
                try validateElementTableIdx(0, type: funcref, client: &client)
                let initExpr = try parseElementOffsetInitExpr(tableIndex: 0, client: &client)
                let indexCount = try parseIndexCountForElementSection(elementNum: elementNum)
                try parseAndAppendExpressionElement(
                    kind: .Active,
                    elementType: funcref,
                    tableIndex: 0,
                    initExpr: initExpr,
                    indexCount: indexCount,
                    elementNum: elementNum,
                    client: &client
                )

            case 0x05:
                guard let refType = parseWasmRefType(reader: &reader, client: &client) else {
                    throw fail("can't parse reftype in elem section")
                }
                let indexCount = try parseIndexCountForElementSection(elementNum: elementNum)
                try parseAndAppendExpressionElement(
                    kind: .Passive,
                    elementType: refType,
                    tableIndex: nil,
                    initExpr: nil,
                    indexCount: indexCount,
                    elementNum: elementNum,
                    client: &client
                )

            case 0x06:
                guard let tableIndex = reader.parseVarUInt32() else {
                    throw fail("can't get \(elementNum)th Element table index")
                }
                let tableCount = client.tableCount()
                guard tableIndex < tableCount else {
                    throw fail("Element section for Table \(tableIndex) exceeds available Table \(tableCount)")
                }
                let initExpr = try parseElementOffsetInitExpr(tableIndex: tableIndex, client: &client)
                guard let refType = parseWasmRefType(reader: &reader, client: &client) else {
                    throw fail("can't parse reftype in elem section")
                }
                try validateElementTableIdx(tableIndex, type: refType, client: &client)
                let indexCount = try parseIndexCountForElementSection(elementNum: elementNum)
                try parseAndAppendExpressionElement(
                    kind: .Active,
                    elementType: refType,
                    tableIndex: tableIndex,
                    initExpr: initExpr,
                    indexCount: indexCount,
                    elementNum: elementNum,
                    client: &client
                )

            case 0x07:
                guard let refType = parseWasmRefType(reader: &reader, client: &client) else {
                    throw fail("can't parse reftype in elem section")
                }
                let indexCount = try parseIndexCountForElementSection(elementNum: elementNum)
                try parseAndAppendExpressionElement(
                    kind: .Declared,
                    elementType: refType,
                    tableIndex: nil,
                    initExpr: nil,
                    indexCount: indexCount,
                    elementNum: elementNum,
                    client: &client
                )

            default:
                throw fail("can't get \(elementNum)th Element reserved byte")
            }
        }
    }

    // MARK: - Code Section

    func parseCode() -> Never {
        // The Code section is handled specially in StreamingParser.
        preconditionFailure()
    }

    // MARK: - Data Section

    mutating func parseData(client: inout JSC.Wasm.WasmStreamingClientFacade) throws(WasmSectionParseError) {
        guard let segmentCount = reader.parseVarUInt32() else {
            throw fail("can't get Data section's count")
        }
        guard UInt64(segmentCount) <= UInt64(config.maxDataSegments) else {
            throw fail("Data section's count is too big \(segmentCount) maximum \(config.maxDataSegments)")
        }
        if let expectedCount = client.numberOfDataSegments() {
            guard segmentCount == expectedCount else {
                throw fail("Data section's count \(segmentCount) is different from Data Count section's count \(expectedCount)")
            }
        }

        guard client.reserveCapacity(.DataSegments, segmentCount) else {
            throw fail("can't allocate enough memory for Data section's \(segmentCount) segments")
        }

        let memoryCount = client.memoryCount()
        let dummyInitExpr = JSC.Wasm.WasmInitExpr(opcode: Opcode.i32Const, isExtended: false, bits: 0)

        for segmentNumber in 0..<segmentCount {
            guard let dataFlag = reader.parseVarUInt32() else {
                throw fail("can't get \(segmentNumber)th Data segment's flag")
            }

            switch dataFlag {
            case 0x00, 0x02:
                let memoryIndex: UInt32
                if dataFlag == 0x02 {
                    guard let parsedIndex = reader.parseVarUInt32() else {
                        throw fail("can't get \(segmentNumber)th Data segment's index")
                    }
                    memoryIndex = parsedIndex
                } else {
                    memoryIndex = 0
                }
                guard memoryIndex < memoryCount else {
                    throw fail(
                        "\(segmentNumber)th Data segment has index \(memoryIndex) which exceeds the number of Memories \(memoryCount)"
                    )
                }

                let initExpr = try parseDataOffsetInitExpr(memoryIndex: memoryIndex, client: &client)
                let byteRange = try parseDataSegmentBytes(segmentNumber: segmentNumber)
                let bytesSpan = reader.source.extracting(byteRange)
                let appendedActive = withNonNullCxxSpan(bytesSpan) { bytesArg in
                    client.appendDataSegment(true, initExpr, memoryIndex, bytesArg)
                }
                guard appendedActive else {
                    throw fail("can't allocate enough memory for \(segmentNumber)th Data segment of size \(byteRange.count)")
                }

            case 0x01:
                let byteRange = try parseDataSegmentBytes(segmentNumber: segmentNumber)
                let bytesSpan = reader.source.extracting(byteRange)
                let appendedPassive = withNonNullCxxSpan(bytesSpan) { bytesArg in
                    client.appendDataSegment(false, dummyInitExpr, 0, bytesArg)
                }
                guard appendedPassive else {
                    throw fail("can't allocate enough memory for \(segmentNumber)th Data segment of size \(byteRange.count)")
                }

            default:
                throw fail("unknown \(segmentNumber)th Data segment's flag")
            }
        }
    }

    // MARK: - Data Count Section

    mutating func parseDataCount(client: inout JSC.Wasm.WasmStreamingClientFacade) throws(WasmSectionParseError) {
        guard let numberOfDataSegments = reader.parseVarUInt32() else {
            throw fail("can't get Data Count section's count")
        }
        guard UInt64(numberOfDataSegments) <= UInt64(config.maxDataSegments) else {
            throw fail("Data Count section's count is too big \(numberOfDataSegments) maximum \(config.maxDataSegments)")
        }

        client.setNumberOfDataSegments(numberOfDataSegments)
    }

    // MARK: - Exception (Tag) Section

    mutating func parseException(client: inout JSC.Wasm.WasmStreamingClientFacade) throws(WasmSectionParseError) {
        guard let exceptionCount = reader.parseVarUInt32() else {
            throw fail("can't get Exception section's count")
        }
        guard UInt64(exceptionCount) <= UInt64(config.maxExceptions) else {
            throw fail("Exception section's count is too big \(exceptionCount) maximum \(config.maxExceptions)")
        }

        guard client.reserveCapacity(.InternalExceptionSignatures, exceptionCount) else {
            throw fail("can't allocate enough memory for \(exceptionCount) exceptions")
        }

        let typeCount = client.typeCount()
        for exceptionNumber in 0..<exceptionCount {
            guard let tagType = reader.parseUInt8() else {
                throw fail("can't get \(exceptionNumber)th Exception tag type")
            }
            guard tagType == 0 else {
                throw fail("\(exceptionNumber)th Exception has tag type \(tagType) but the only supported tag type is 0")
            }

            guard let typeNumber = reader.parseVarUInt32() else {
                throw fail("can't get \(exceptionNumber)th Exception's type number")
            }
            guard typeNumber < typeCount else {
                throw fail("\(exceptionNumber)th Exception type number is invalid \(typeNumber)")
            }
            guard client.rttKind(typeNumber) == .Function else {
                throw fail("\(exceptionNumber)th Exception type \(typeNumber) doesn't have a function signature")
            }
            guard client.rttReturnsVoid(typeNumber) else {
                throw fail("\(exceptionNumber)th Exception type cannot have a non-void return type \(typeNumber)")
            }

            client.appendInternalExceptionSignature(typeNumber)
        }
    }

    // MARK: - Custom Section

    mutating func parseCustom(client: inout JSC.Wasm.WasmStreamingClientFacade) throws(WasmSectionParseError) {
        // customSections.count is bounded by maxModuleSize.
        let customSectionNumber = client.customSectionCount() &+ 1
        guard client.reserveCapacity(.CustomSections, customSectionNumber) else {
            throw fail("can't allocate enough memory for \(customSectionNumber)th custom section")
        }

        guard let nameLen = reader.parseVarUInt32() else {
            throw fail("can't get \(customSectionNumber)th custom section's name length")
        }
        guard let nameRange = reader.consumeUTF8Range(nameLen) else {
            throw fail("nameLen get \(customSectionNumber)th custom section's name of length \(nameLen)")
        }
        let nameSpan = reader.source.extracting(nameRange)

        let payloadSpan = reader.source.extracting(reader.offset..<reader.source.count)
        reader.advance(to: reader.source.count)

        if spanEqualsASCII(nameSpan, "name") {
            if let error = parseWasmNameSection(source: payloadSpan, client: &client), config.dumpWarnings {
                let prefix = "Could not parse name section: "
                let errorSpan = error.utf8Span.span
                if !errorSpan.isEmpty {
                    JSC.Wasm.wasmLogWarning(prefix.utf8Span.span, errorSpan)
                }
            }
        } else if spanEqualsASCII(nameSpan, "metadata.code.branch_hint") {
            _ = parseWasmBranchHintsSection(source: payloadSpan, client: &client)
        } else if spanEqualsASCII(nameSpan, "sourceMappingURL") {
            _ = parseWasmSourceMappingURLSection(source: payloadSpan, client: &client)
        }

        let appendedCustom = withNonNullCxxSpan(nameSpan) { nameArg in
            withNonNullCxxSpan(payloadSpan) { payloadArg in
                client.appendCustomSection(nameArg, payloadArg)
            }
        }
        guard appendedCustom else {
            throw fail("can't allocate enough memory for \(customSectionNumber)th custom section's \(payloadSpan.count) bytes")
        }
    }

    // MARK: - Section Parsing Helpers

    private mutating func parseResizableLimits(limitType: LimitsType) throws(WasmSectionParseError) -> ResizableLimits {
        let hasMaxMask: UInt8 = 1
        let isSharedMask: UInt8 = 1 << 1
        let is64BitMask: UInt8 = 1 << 2
        let invalidFlagsMask: UInt8 = ~0x07

        guard let flags = reader.parseUInt8() else {
            throw fail("can't parse resizable limits flags")
        }
        guard (flags & invalidFlagsMask) == 0 else {
            throw fail("resizable limits flag are not valid \(formatHex2Lowercase(flags))")
        }
        if limitType != .memory && (flags & isSharedMask) != 0 {
            throw fail("can't use shared limits for non memory")
        }

        let isShared = (flags & isSharedMask) != 0
        let is64Bit = (flags & is64BitMask) != 0
        if isShared && !config.useFaultSignalHandler {
            throw fail("shared memory is not enabled")
        }
        if is64Bit && !config.useMemory64 {
            throw fail("Memory64 is not enabled")
        }

        let initial: UInt64
        if is64Bit {
            guard let initial64 = reader.parseVarUInt64() else {
                throw fail("can't parse resizable limits initial page count")
            }
            initial = initial64
        } else {
            guard let initial32 = reader.parseVarUInt32() else {
                throw fail("can't parse resizable limits initial page count")
            }
            initial = UInt64(initial32)
        }

        var maximum: UInt64?
        if (flags & hasMaxMask) != 0 {
            let maximumInt: UInt64
            if is64Bit {
                guard let parsedMax = reader.parseVarUInt64() else {
                    throw fail("can't parse resizable limits maximum page count")
                }
                maximumInt = parsedMax
            } else {
                guard let parsedMax = reader.parseVarUInt32() else {
                    throw fail("can't parse resizable limits maximum page count")
                }
                maximumInt = UInt64(parsedMax)
            }
            guard initial <= maximumInt else {
                throw fail("resizable limits has an initial page count of \(initial) which is greater than its maximum \(maximumInt)")
            }
            maximum = maximumInt
        }

        if isShared && maximum == nil {
            throw fail("shared memory must have a maximum size")
        }

        return ResizableLimits(initial: initial, maximum: maximum, isShared: isShared, is64Bit: is64Bit)
    }

    private mutating func parseGlobalType(
        client: inout JSC.Wasm.WasmStreamingClientFacade
    ) throws(WasmSectionParseError) -> (type: JSC.Wasm.WasmType, isMutable: Bool) {
        guard let type = parseWasmValueType(reader: &reader, client: &client) else {
            throw fail("can't get Global's value type")
        }
        guard let mutabilityRaw = reader.parseUInt8() else {
            throw fail("can't get Global type's mutability")
        }
        guard mutabilityRaw == 0x0 || mutabilityRaw == 0x1 else {
            throw fail("invalid Global's mutability: 0x\(formatHex2Lowercase(mutabilityRaw))")
        }
        return (type: type, isMutable: mutabilityRaw == 0x1)
    }

    private mutating func parseInitExpr(
        expectedType: JSC.Wasm.WasmType,
        client: inout JSC.Wasm.WasmStreamingClientFacade
    ) throws(WasmSectionParseError) -> InitExprResult {
        let initialOffset = reader.offset
        guard let opcode = reader.parseUInt8() else {
            throw fail("can't get init_expr's opcode")
        }

        var bitsOrImportNumber: UInt64 = 0
        var vectorLow: UInt64 = 0
        var vectorHigh: UInt64 = 0
        var resultType = JSC.Wasm.WasmType.void

        switch opcode {
        case Opcode.i32Const:
            guard let constant = reader.parseVarInt32() else {
                throw fail("can't get constant value for init_expr's i32.const")
            }
            bitsOrImportNumber = UInt64(bitPattern: Int64(constant))
            resultType = .i32

        case Opcode.i64Const:
            guard let constant = reader.parseVarInt64() else {
                throw fail("can't get constant value for init_expr's i64.const")
            }
            bitsOrImportNumber = UInt64(bitPattern: constant)
            resultType = .i64

        case Opcode.f32Const:
            guard let constant = reader.parseUInt32() else {
                throw fail("can't get constant value for init_expr's f32.const")
            }
            bitsOrImportNumber = UInt64(constant)
            resultType = .f32

        case Opcode.f64Const:
            guard let constant = reader.parseUInt64() else {
                throw fail("can't get constant value for init_expr's f64.const")
            }
            bitsOrImportNumber = constant
            resultType = .f64

        case Opcode.extSIMD:
            guard config.hasB3JIT else {
                throw fail("wasm-simd is not supported")
            }
            guard config.useSIMD else {
                throw fail("SIMD must be enabled")
            }
            guard let simdOpcode = reader.parseUInt8() else {
                throw fail("can't get init_expr's simd opcode")
            }
            guard simdOpcode == Opcode.simdV128Const else {
                throw fail("unknown init_expr simd opcode \(opcode)")
            }
            guard let constant = reader.parseImmByteArray16() else {
                throw fail("get constant value for init_expr's v128.const")
            }
            vectorLow = constant.0
            vectorHigh = constant.1
            resultType = .v128

        case Opcode.getGlobal:
            guard let index = reader.parseVarUInt32() else {
                throw fail("can't get get_global's index")
            }
            let globalCount = client.globalCount()
            guard index < globalCount else {
                throw fail("get_global's index \(index) exceeds the number of globals \(globalCount)")
            }
            guard client.globalIsImmutable(index) else {
                throw fail("get_global import kind index \(index) is mutable ")
            }
            resultType = client.globalType(index)
            bitsOrImportNumber = UInt64(index)

        case Opcode.refNull:
            guard let heapType = parseWasmHeapType(reader: &reader, client: &client) else {
                throw fail("ref.null heaptype must be funcref, externref or type_idx")
            }
            if heapType >= 0 {
                resultType = JSC.Wasm.WasmType(kind: WasmTypeKind.refNull.rawValue, index: client.rttTypeIndex(UInt32(heapType)))
            } else {
                resultType = JSC.Wasm.wasmAbstractRefType(Int8(truncatingIfNeeded: heapType), true)
            }
            bitsOrImportNumber = config.encodedJSNull

        case Opcode.refFunc:
            guard let index = reader.parseVarUInt32() else {
                throw fail("can't get ref.func index")
            }
            let functionIndexSpaceSize = client.functionIndexSpaceSize()
            guard UInt64(index) < UInt64(functionIndexSpaceSize) else {
                throw fail("ref.func index \(index) exceeds the number of functions \(functionIndexSpaceSize)")
            }
            resultType = JSC.Wasm.WasmType(kind: WasmTypeKind.reference.rawValue, index: client.functionRTTTypeIndex(index))
            bitsOrImportNumber = UInt64(index)

        case Opcode.extGC:
            break

        default:
            throw fail("unknown init_expr opcode \(opcode)")
        }

        // Don't consume the opcode byte unless it's an End so that the extended
        // parsing mode below can consume it if needed.
        guard let endOpcode = reader.peekUInt8() else {
            throw fail("can't get init_expr's end opcode")
        }

        if endOpcode == Opcode.end && opcode != Opcode.extGC {
            // peekUInt8() succeeded, so offset < source.count.
            reader.skip(1)
            return InitExprResult(
                opcode: opcode,
                isExtendedConstantExpression: false,
                bitsOrImportNumber: bitsOrImportNumber,
                vectorLow: vectorLow,
                vectorHigh: vectorHigh,
                resultType: resultType
            )
        }

        // If an End doesn't appear, we have to assume it's an extended constant expression
        // and use the full Wasm expression parser to validate.
        // initialOffset + offsetInSource <= maxModuleSize (1 GiB).
        let offsetOfExprInSource = initialOffset &+ offsetInSource
        let exprSlice = reader.source.extracting(initialOffset..<reader.source.count)
        let initExprOffset: Int
        let maxStackHeight: UInt32
        switch validateExtendedConstantExpression(
            source: exprSlice,
            offsetInSource: offsetOfExprInSource,
            expectedType: expectedType,
            config: config,
            client: &client
        ) {
        case .error(let error):
            throw WasmSectionParseError(message: error)
        case .valid(let parsed):
            initExprOffset = parsed.consumedBytes
            maxStackHeight = parsed.maxStackHeight
        }

        // initialOffset + initExprOffset <= reader.source.count <= Int.max.
        reader.advance(to: initialOffset &+ initExprOffset)
        let exprBytes = reader.source.extracting(initialOffset..<reader.offset)
        let exprIndex = client.appendConstantExpression(exprBytes, offsetOfExprInSource, maxStackHeight)
        guard exprIndex != UInt64.max else {
            throw fail("could not allocate memory for init expr")
        }

        return InitExprResult(
            opcode: opcode,
            isExtendedConstantExpression: true,
            bitsOrImportNumber: exprIndex,
            vectorLow: 0,
            vectorHigh: 0,
            resultType: expectedType
        )
    }

    private mutating func parseI32InitExpr(
        failMessage: Swift.String,
        client: inout JSC.Wasm.WasmStreamingClientFacade
    ) throws(WasmSectionParseError) -> JSC.Wasm.WasmInitExpr {
        let initResult = try parseInitExpr(expectedType: .i32, client: &client)
        guard initResult.resultType.isI32 else {
            throw fail(failMessage)
        }
        return JSC.Wasm.WasmInitExpr(
            opcode: initResult.opcode,
            isExtended: initResult.isExtendedConstantExpression,
            bits: initResult.bitsOrImportNumber
        )
    }

    private mutating func parseI64InitExpr(
        failMessage: Swift.String,
        client: inout JSC.Wasm.WasmStreamingClientFacade
    ) throws(WasmSectionParseError) -> JSC.Wasm.WasmInitExpr {
        let initResult = try parseInitExpr(expectedType: .i64, client: &client)
        guard initResult.resultType.isI64 else {
            throw fail(failMessage)
        }
        return JSC.Wasm.WasmInitExpr(
            opcode: initResult.opcode,
            isExtended: initResult.isExtendedConstantExpression,
            bits: initResult.bitsOrImportNumber
        )
    }

    private mutating func parseElementOffsetInitExpr(
        tableIndex: UInt32,
        client: inout JSC.Wasm.WasmStreamingClientFacade
    ) throws(WasmSectionParseError) -> JSC.Wasm.WasmInitExpr {
        if client.tableIs64Bit(tableIndex) {
            return try parseI64InitExpr(failMessage: "Element init_expr must produce an i64", client: &client)
        }
        return try parseI32InitExpr(failMessage: "Element init_expr must produce an i32", client: &client)
    }

    private mutating func parseDataOffsetInitExpr(
        memoryIndex: UInt32,
        client: inout JSC.Wasm.WasmStreamingClientFacade
    ) throws(WasmSectionParseError) -> JSC.Wasm.WasmInitExpr {
        if client.memoryIs64Bit(memoryIndex) {
            return try parseI64InitExpr(failMessage: "Data init_expr must produce an i64", client: &client)
        }
        return try parseI32InitExpr(failMessage: "Data init_expr must produce an i32", client: &client)
    }

    private mutating func parseDataSegmentBytes(
        segmentNumber: UInt32
    ) throws(WasmSectionParseError) -> Range<Int> {
        guard let dataByteLength = reader.parseVarUInt32() else {
            throw fail("can't get \(segmentNumber)th Data segment's data byte length")
        }
        guard UInt64(dataByteLength) <= UInt64(config.maxModuleSize) else {
            throw fail("\(segmentNumber)th Data segment's data byte length is too big \(dataByteLength) maximum \(config.maxModuleSize)")
        }
        guard let byteRange = reader.consumeBytes(Int(dataByteLength)) else {
            throw fail("can't get data bytes from \(segmentNumber)th Data segment")
        }
        return byteRange
    }

    private func validateElementTableIdx(
        _ tableIndex: UInt32,
        type: JSC.Wasm.WasmType,
        client: inout JSC.Wasm.WasmStreamingClientFacade
    ) throws(WasmSectionParseError) {
        let tableCount = client.tableCount()
        guard tableIndex < tableCount else {
            throw fail("Element section for Table \(tableIndex) exceeds available Table \(tableCount)")
        }
        guard JSC.Wasm.wasmIsSubtype(type, client.tableWasmType(tableIndex)) else {
            throw fail("Table \(tableIndex) must have type '\(wasmTypeDescription(type))' to have an element section")
        }
    }

    private mutating func parseElementKind() throws(WasmSectionParseError) {
        guard let elementKind = reader.parseUInt8() else {
            throw fail("can't get element kind")
        }
        guard elementKind == 0 else {
            throw fail("element kind must be zero")
        }
    }

    private mutating func parseIndexCountForElementSection(elementNum: UInt32) throws(WasmSectionParseError) -> UInt32 {
        guard let indexCount = reader.parseVarUInt32() else {
            throw fail("can't get \(elementNum)th index count for Element section")
        }
        guard UInt64(indexCount) <= UInt64(config.maxTableEntries) else {
            throw fail("Element section's \(elementNum)th index count of \(indexCount) is too big, maximum \(config.maxTableEntries)")
        }
        return indexCount
    }

    private mutating func parseAndAppendIndexElement(
        kind: JSC.Wasm.WasmElementKind,
        elementType: JSC.Wasm.WasmType,
        tableIndex: UInt32?,
        initExpr: JSC.Wasm.WasmInitExpr?,
        indexCount: UInt32,
        elementNum: UInt32,
        client: inout JSC.Wasm.WasmStreamingClientFacade
    ) throws(WasmSectionParseError) {
        var initTypes: [JSC.Wasm.WasmElementInitType] = []
        var initialBitsOrIndices: [UInt64] = []
        initTypes.reserveCapacity(Int(indexCount))
        initialBitsOrIndices.reserveCapacity(Int(indexCount))

        let functionIndexSpaceSize = client.functionIndexSpaceSize()
        for index in 0..<indexCount {
            guard let functionIndex = reader.parseVarUInt32() else {
                throw fail("can't get Element section's \(elementNum)th element's \(index)th index")
            }
            guard UInt64(functionIndex) < UInt64(functionIndexSpaceSize) else {
                throw fail(
                    "Element section's \(elementNum)th element's \(index)th index is \(functionIndex) which exceeds the function index space size of \(functionIndexSpaceSize)"
                )
            }

            client.addDeclaredFunction(functionIndex)
            initTypes.append(.FromRefFunc)
            initialBitsOrIndices.append(UInt64(functionIndex))
        }

        try appendElement(
            kind: kind,
            elementType: elementType,
            tableIndex: tableIndex,
            initExpr: initExpr,
            initTypes: initTypes,
            initialBitsOrIndices: initialBitsOrIndices,
            indexCount: indexCount,
            client: &client
        )
    }

    private mutating func parseAndAppendExpressionElement(
        kind: JSC.Wasm.WasmElementKind,
        elementType: JSC.Wasm.WasmType,
        tableIndex: UInt32?,
        initExpr: JSC.Wasm.WasmInitExpr?,
        indexCount: UInt32,
        elementNum: UInt32,
        client: inout JSC.Wasm.WasmStreamingClientFacade
    ) throws(WasmSectionParseError) {
        var initTypes: [JSC.Wasm.WasmElementInitType] = []
        var initialBitsOrIndices: [UInt64] = []
        initTypes.reserveCapacity(Int(indexCount))
        initialBitsOrIndices.reserveCapacity(Int(indexCount))

        for _ in 0..<indexCount {
            let initResult = try parseInitExpr(expectedType: elementType, client: &client)
            guard JSC.Wasm.wasmIsSubtype(initResult.resultType, elementType) else {
                throw fail(
                    "Element section's \(elementNum)th element's init_expr opcode of type \(initResult.resultType.kindName) doesn't match element's type \(elementType.kindName)"
                )
            }

            let initType: JSC.Wasm.WasmElementInitType
            if initResult.isExtendedConstantExpression {
                initType = .FromExtendedExpression
            } else if initResult.opcode == Opcode.getGlobal {
                initType = .FromGlobal
            } else if initResult.opcode == Opcode.refFunc {
                initType = .FromRefFunc
                client.addDeclaredFunction(UInt32(truncatingIfNeeded: initResult.bitsOrImportNumber))
            } else if initResult.opcode == Opcode.refNull {
                initType = .FromRefNull
            } else {
                preconditionFailure()
            }

            initTypes.append(initType)
            initialBitsOrIndices.append(initResult.bitsOrImportNumber)
        }

        try appendElement(
            kind: kind,
            elementType: elementType,
            tableIndex: tableIndex,
            initExpr: initExpr,
            initTypes: initTypes,
            initialBitsOrIndices: initialBitsOrIndices,
            indexCount: indexCount,
            client: &client
        )
    }

    private func appendElement(
        kind: JSC.Wasm.WasmElementKind,
        elementType: JSC.Wasm.WasmType,
        tableIndex: UInt32?,
        initExpr: JSC.Wasm.WasmInitExpr?,
        initTypes: [JSC.Wasm.WasmElementInitType],
        initialBitsOrIndices: [UInt64],
        indexCount: UInt32,
        client: inout JSC.Wasm.WasmStreamingClientFacade
    ) throws(WasmSectionParseError) {
        let dummyInitExpr = JSC.Wasm.WasmInitExpr(opcode: Opcode.i32Const, isExtended: false, bits: 0)
        let emptyInit: InlineArray<1, JSC.Wasm.WasmElementInitType> = [.FromRefNull]
        let emptyBits: InlineArray<1, UInt64> = [0]
        let appended = client.appendElement(
            kind,
            elementType,
            tableIndex ?? 0,
            initExpr ?? dummyInitExpr,
            initTypes.isEmpty ? emptyInit.span.extracting(first: 0) : initTypes.span,
            initialBitsOrIndices.isEmpty ? emptyBits.span.extracting(first: 0) : initialBitsOrIndices.span
        )
        guard appended else {
            throw fail("can't allocate memory for \(indexCount) Element init_exprs")
        }
    }

    @inline(never)
    private func fail(_ message: Swift.String) -> WasmSectionParseError {
        wasmSectionFail(at: reader.offset, offsetInSource: offsetInSource, message)
    }
}

// MARK: - Formatting and Byte Helpers

@inline(never)
private func wasmTypeDescription(_ type: JSC.Wasm.WasmType) -> Swift.String {
    Swift.String(JSC.Wasm.wasmTypeToString(type))
}

@inline(never)
private func formatHex2Lowercase(_ value: UInt8) -> Swift.String {
    let digits = "0123456789abcdef".utf8
    let highIndex = digits.index(digits.startIndex, offsetBy: Int(value >> 4))
    let lowIndex = digits.index(digits.startIndex, offsetBy: Int(value & 0x0F))
    return Swift.String(decoding: [digits[highIndex], digits[lowIndex]], as: UTF8.self)
}

@inline(never)
private func decodeUTF8(_ span: Span<UInt8>) -> Swift.String {
    Swift.String(decoding: copyBytes(span), as: UTF8.self)
}

private func copyBytes(_ span: Span<UInt8>) -> [UInt8] {
    if span.isEmpty {
        return []
    }
    var bytes: [UInt8] = []
    bytes.reserveCapacity(span.count)
    for index in span.indices {
        bytes.append(span[index])
    }
    return bytes
}

private func spanEqualsASCII(_ span: Span<UInt8>, _ literal: Swift.String) -> Bool {
    let literalSpan = literal.utf8Span.span
    guard span.count == literalSpan.count else {
        return false
    }
    for index in span.indices where span[index] != literalSpan[index] {
        return false
    }
    return true
}

#endif // _pointerBitWidth(_64)
