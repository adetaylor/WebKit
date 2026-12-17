// Copyright (C) 2017 Apple Inc. All rights reserved.
// Copyright (C) 2022 Leaning Technologies Inc. All rights reserved.
// Copyright (C) 2024-2025 Apple Inc. All rights reserved.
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

private enum WasmNameType: UInt8 {
    case module = 0
    case function = 1
    case local = 2
}

@inline(never)
private func customSectionFail(at offset: Int, _ message: Swift.String) -> Swift.String {
    "WebAssembly.Module doesn't parse at byte \(offset): \(message)"
}

private enum NameSectionError: UInt8 {
    case moduleNameLength
    case moduleNameBytes
    case functionCount
    case functionIndex
    case functionIndexOutOfRange
    case functionNameLength
    case functionNameBytes
    case localFunctionCount
    case localFunctionIndex
    case localCount
    case localIndex
    case localNameLength
    case localNameBytes
    case allocateFunctionNames
    case nameType
    case payloadLength
    case payloadLengthTooBig
    case payloadSizeMismatch
}

private enum BranchHintsError: UInt8 {
    case functionCount
    case functionIndex
    case invalidFunctionIndex
    case hintCount
    case branchOffset
    case invalidBranchOffset
    case payloadSize
    case invalidPayloadSize
    case invalidBranchHint
}

@inline(never)
private func nameSectionFail(
    at offset: Int,
    _ error: NameSectionError,
    _ a: UInt32 = 0,
    _ b: UInt32 = 0,
    _ c: Int = 0,
    payload: Int = 0
) -> Swift.String {
    switch error {
    case .moduleNameLength:
        return customSectionFail(at: offset, "can't get module's name length for payload \(payload)")
    case .moduleNameBytes:
        return customSectionFail(at: offset, "can't get module's name of length \(a) for payload \(payload)")
    case .functionCount:
        return customSectionFail(at: offset, "can't get function count for payload \(payload)")
    case .functionIndex:
        return customSectionFail(at: offset, "can't get function \(a) index for payload \(payload)")
    case .functionIndexOutOfRange:
        return customSectionFail(at: offset, "function \(a) index \(b) is larger than function index space \(c) for payload \(payload)")
    case .functionNameLength:
        return customSectionFail(at: offset, "can't get functions \(a)'s name length for payload \(payload)")
    case .functionNameBytes:
        return customSectionFail(at: offset, "can't get function \(a)'s name of length \(b) for payload \(payload)")
    case .localFunctionCount:
        return customSectionFail(at: offset, "can't get function count for local name payload \(payload)")
    case .localFunctionIndex:
        return customSectionFail(at: offset, "can't get local's function index for payload \(payload)")
    case .localCount:
        return customSectionFail(at: offset, "can't get local count for payload \(payload)")
    case .localIndex:
        return customSectionFail(at: offset, "can't get local \(a) index for payload \(payload)")
    case .localNameLength:
        return customSectionFail(at: offset, "can't get local \(a)'s name length for payload \(payload)")
    case .localNameBytes:
        return customSectionFail(at: offset, "can't get local \(a)'s name of length \(b) for payload \(payload)")
    case .allocateFunctionNames:
        return customSectionFail(at: offset, "can't allocate enough memory for function names")
    case .nameType:
        return customSectionFail(at: offset, "can't get name type for payload \(payload)")
    case .payloadLength:
        return customSectionFail(at: offset, "can't get payload length for payload \(payload)")
    case .payloadLengthTooBig:
        return customSectionFail(at: offset, "payload length is too big for payload \(payload)")
    case .payloadSizeMismatch:
        return customSectionFail(at: offset, "payload for name section is not correct size, expected \(a) got \(c)")
    }
}

@inline(never)
private func branchHintsFail(at offset: Int, _ error: BranchHintsError, _ a: UInt32 = 0, _ b: UInt32 = 0) -> Swift.String {
    switch error {
    case .functionCount:
        return customSectionFail(at: offset, "can't get function count")
    case .functionIndex:
        return customSectionFail(at: offset, "can't get function index for function \(a)")
    case .invalidFunctionIndex:
        return customSectionFail(at: offset, "invalid function index \(b) for function \(a)")
    case .hintCount:
        return customSectionFail(at: offset, "can't get number of hints for function \(a)")
    case .branchOffset:
        return customSectionFail(at: offset, "can't get branch offset for hint \(a)")
    case .invalidBranchOffset:
        return customSectionFail(at: offset, "invalid branch offset \(b) for hint \(a)")
    case .payloadSize:
        return customSectionFail(at: offset, "can't get payload size for hint \(a)")
    case .invalidPayloadSize:
        return customSectionFail(at: offset, "invalid payload size for hint \(a)")
    case .invalidBranchHint:
        return customSectionFail(at: offset, "can't get or invalid branch hint value for hint \(a)")
    }
}

// MARK: - Name Section

private func parseModuleNamePayload(
    _ reader: inout WasmBinaryReader,
    client: inout JSC.Wasm.WasmStreamingClientFacade,
    payloadNumber: Int
) -> Swift.String? {
    guard let nameLen = reader.parseVarUInt32() else {
        return nameSectionFail(at: reader.offset, .moduleNameLength, payload: payloadNumber)
    }
    let nameOffset = reader.offset
    guard let nameRange = reader.consumeUTF8Range(nameLen) else {
        return nameSectionFail(at: nameOffset, .moduleNameBytes, nameLen, payload: payloadNumber)
    }

    let ok = withNonNullCxxSpan(reader.source.extracting(nameRange)) { nameSpan in
        client.setNameSectionModuleName(nameSpan)
    }
    if !ok {
        return nameSectionFail(at: nameOffset, .moduleNameBytes, nameLen, payload: payloadNumber)
    }
    return nil
}

private func parseFunctionNamesPayload(
    _ reader: inout WasmBinaryReader,
    client: inout JSC.Wasm.WasmStreamingClientFacade,
    functionIndexSpaceSize: Int,
    payloadNumber: Int
) -> Swift.String? {
    guard let count = reader.parseVarUInt32() else {
        return nameSectionFail(at: reader.offset, .functionCount, payload: payloadNumber)
    }

    var entries = UniqueArray<JSC.Wasm.WasmFunctionNameEntry>()
    if let reserveCount = Int(exactly: count), reserveCount <= 1024 * 1024 {
        entries.reserveCapacity(reserveCount)
    }

    for function in 0..<count {
        guard let index = reader.parseVarUInt32() else {
            return nameSectionFail(at: reader.offset, .functionIndex, function, payload: payloadNumber)
        }
        guard UInt64(index) < UInt64(functionIndexSpaceSize) else {
            return nameSectionFail(
                at: reader.offset,
                .functionIndexOutOfRange,
                function,
                index,
                functionIndexSpaceSize,
                payload: payloadNumber
            )
        }
        guard let nameLen = reader.parseVarUInt32() else {
            return nameSectionFail(at: reader.offset, .functionNameLength, function, payload: payloadNumber)
        }
        let nameOffset = reader.offset
        guard let nameRange = reader.consumeUTF8Range(nameLen) else {
            return nameSectionFail(at: nameOffset, .functionNameBytes, function, nameLen, payload: payloadNumber)
        }

        entries.append(
            JSC.Wasm.WasmFunctionNameEntry(
                index: index,
                offset: UInt32(nameRange.lowerBound),
                length: UInt32(nameRange.count)
            )
        )
    }

    if !entries.isEmpty {
        let failedIdx = client.setNameSectionFunctionNames(reader.source, entries.span)
        if failedIdx != UInt32.max {
            let e = entries[Int(failedIdx)]
            return nameSectionFail(at: Int(e.offset), .functionNameBytes, failedIdx, e.length, payload: payloadNumber)
        }
    }

    return nil
}

private func parseLocalNamesPayload(_ reader: inout WasmBinaryReader, payloadNumber: Int) -> Swift.String? {
    // Ignore local names for now, we don't do anything with them but we still need to parse them in order to properly ignore them.
    guard let functionCount = reader.parseVarUInt32() else {
        return nameSectionFail(at: reader.offset, .localFunctionCount, payload: payloadNumber)
    }

    for _ in 0..<functionCount {
        guard reader.parseVarUInt32() != nil else {
            return nameSectionFail(at: reader.offset, .localFunctionIndex, payload: payloadNumber)
        }
        guard let count = reader.parseVarUInt32() else {
            return nameSectionFail(at: reader.offset, .localCount, payload: payloadNumber)
        }
        for local in 0..<count {
            guard reader.parseVarUInt32() != nil else {
                return nameSectionFail(at: reader.offset, .localIndex, local, payload: payloadNumber)
            }
            guard let nameLen = reader.parseVarUInt32() else {
                return nameSectionFail(at: reader.offset, .localNameLength, local, payload: payloadNumber)
            }
            guard reader.consumeUTF8Range(nameLen) != nil else {
                return nameSectionFail(at: reader.offset, .localNameBytes, local, nameLen, payload: payloadNumber)
            }
        }
    }

    return nil
}

func parseWasmNameSection(
    source: Span<UInt8>,
    client: inout JSC.Wasm.WasmStreamingClientFacade
) -> Swift.String? {
    var reader = WasmBinaryReader(source: source)
    let functionIndexSpaceSize = client.functionIndexSpaceSize()

    guard client.prepareNameSection() else {
        return nameSectionFail(at: reader.offset, .allocateFunctionNames)
    }

    var payloadNumber = 0
    while reader.offset < source.count {
        guard let nameType = reader.parseUInt7() else {
            return nameSectionFail(at: reader.offset, .nameType, payload: payloadNumber)
        }
        guard let payloadLength = reader.parseVarUInt32() else {
            return nameSectionFail(at: reader.offset, .payloadLength, payload: payloadNumber)
        }
        guard let payloadByteCount = Int(exactly: payloadLength), payloadByteCount <= reader.remainingCount else {
            return nameSectionFail(at: reader.offset, .payloadLengthTooBig, payload: payloadNumber)
        }

        let payloadStart = reader.offset

        guard let parsedNameType = WasmNameType(rawValue: nameType) else {
            // Unknown name section entries are simply ignored. This allows us to support newer toolchains without breaking older features.
            _ = reader.consumeBytes(payloadByteCount)
            // Each payload consumes at least 2 bytes of `source`, so `payloadNumber` cannot overflow.
            payloadNumber &+= 1
            continue
        }

        let payloadError: Swift.String?
        switch parsedNameType {
        case .module:
            payloadError = parseModuleNamePayload(&reader, client: &client, payloadNumber: payloadNumber)
        case .function:
            payloadError = parseFunctionNamesPayload(
                &reader,
                client: &client,
                functionIndexSpaceSize: functionIndexSpaceSize,
                payloadNumber: payloadNumber
            )
        case .local:
            payloadError = parseLocalNamesPayload(&reader, payloadNumber: payloadNumber)
        }

        if let payloadError {
            return payloadError
        }

        // `payloadStart + payloadByteCount <= source.count` was checked above, and `reader.offset >= payloadStart`.
        let expectedEnd = payloadStart &+ payloadByteCount
        guard expectedEnd == reader.offset else {
            return nameSectionFail(at: reader.offset, .payloadSizeMismatch, payloadLength, 0, reader.offset &- payloadStart)
        }

        // Each payload consumes at least 2 bytes of `source`, so `payloadNumber` cannot overflow.
        payloadNumber &+= 1
    }

    client.commitNameSection()
    return nil
}

// MARK: - Branch Hints Section

func parseWasmBranchHintsSection(
    source: Span<UInt8>,
    client: inout JSC.Wasm.WasmStreamingClientFacade
) -> Swift.String? {
    var reader = WasmBinaryReader(source: source)

    guard let functionCount = reader.parseVarUInt32() else {
        return branchHintsFail(at: reader.offset, .functionCount)
    }

    var previousFunctionIndex: Int64 = -1
    var functionsBatch = UniqueArray<JSC.Wasm.WasmBranchHintFunctionEntry>()
    var allHints = UniqueArray<JSC.Wasm.WasmBranchHintEntry>()
    if let reserveFn = Int(exactly: functionCount), reserveFn <= 1024 * 1024 {
        functionsBatch.reserveCapacity(reserveFn)
    }
    let estimatedHints = source.count / 3
    if estimatedHints > 0 {
        allHints.reserveCapacity(estimatedHints <= 1024 * 1024 ? estimatedHints : 1024 * 1024)
    }
    let end = UInt(source.count)
    for functionPosition in 0..<functionCount {
        guard let functionIndex = reader.parseVarUInt32() else {
            return branchHintsFail(at: reader.offset, .functionIndex, functionPosition)
        }
        guard Int64(functionIndex) >= previousFunctionIndex else {
            return branchHintsFail(at: reader.offset, .invalidFunctionIndex, functionPosition, functionIndex)
        }

        previousFunctionIndex = Int64(functionIndex)

        guard let hintCount = reader.parseVarUInt32() else {
            return branchHintsFail(at: reader.offset, .hintCount, functionPosition)
        }

        if hintCount == 0 {
            continue
        }

        var previousBranchOffset: Int64 = -1
        let batchStart = UInt32(allHints.count)
        var pos = UInt(reader.offset)

        for hintPosition in 0..<hintCount {
            // pos <= end <= UInt(Int.max), so adding 3 cannot wrap UInt.
            if pos &+ 3 <= end {
                let b0 = source[Int(pos)]
                let b1 = source[Int(pos &+ 1)]
                let b2 = source[Int(pos &+ 2)]
                if b0 < 0x80 && b1 == 1 && b2 <= 1 {
                    let branchOffset = UInt32(b0)
                    guard Int64(branchOffset) >= previousBranchOffset else {
                        reader.offset = Int(pos &+ 1)
                        return branchHintsFail(at: reader.offset, .invalidBranchOffset, hintPosition, branchOffset)
                    }
                    previousBranchOffset = Int64(branchOffset)
                    // pos + 3 <= end was checked above.
                    pos &+= 3
                    let hint: JSC.Wasm.WasmBranchHint = b2 == 0 ? .Unlikely : .Likely
                    allHints.append(JSC.Wasm.WasmBranchHintEntry(branchOffset: branchOffset, hint: hint))
                    continue
                }
            }

            reader.offset = Int(pos)
            guard let branchOffset = reader.parseVarUInt32() else {
                return branchHintsFail(at: reader.offset, .branchOffset, hintPosition)
            }
            guard Int64(branchOffset) >= previousBranchOffset else {
                return branchHintsFail(at: reader.offset, .invalidBranchOffset, hintPosition, branchOffset)
            }

            previousBranchOffset = Int64(branchOffset)

            guard let payloadSize = reader.parseVarUInt32() else {
                return branchHintsFail(at: reader.offset, .payloadSize, hintPosition)
            }
            guard payloadSize == 0x1 else {
                return branchHintsFail(at: reader.offset, .invalidPayloadSize, hintPosition)
            }

            guard let parsedBranchHint = reader.parseVarUInt1() else {
                return branchHintsFail(at: reader.offset, .invalidBranchHint, hintPosition)
            }

            assert(parsedBranchHint == 0 || parsedBranchHint == 1)
            let hint: JSC.Wasm.WasmBranchHint = parsedBranchHint == 0 ? .Unlikely : .Likely
            allHints.append(JSC.Wasm.WasmBranchHintEntry(branchOffset: branchOffset, hint: hint))
            pos = UInt(reader.offset)
        }
        reader.offset = Int(pos)

        functionsBatch.append(
            JSC.Wasm.WasmBranchHintFunctionEntry(
                functionIndex: functionIndex,
                start: batchStart,
                count: hintCount
            )
        )
    }

    if !functionsBatch.isEmpty {
        client.addBranchHintsBatch(functionsBatch.span, allHints.span)
    }

    return nil
}

// MARK: - Source Mapping URL Section

func parseWasmSourceMappingURLSection(
    source: Span<UInt8>,
    client: inout JSC.Wasm.WasmStreamingClientFacade
) -> Swift.String? {
    var reader = WasmBinaryReader(source: source)

    guard let length = reader.parseVarUInt32() else {
        return customSectionFail(at: reader.offset, "can't get source mapping URL length")
    }
    let urlOffset = reader.offset
    guard let urlRange = reader.consumeUTF8Range(length) else {
        return customSectionFail(at: urlOffset, "can't get source mapping URL of length \(length) for payload ")
    }

    let ok = withNonNullCxxSpan(reader.source.extracting(urlRange)) { urlSpan in
        client.setSourceMappingURL(urlSpan)
    }
    if !ok {
        return customSectionFail(at: urlOffset, "can't get source mapping URL of length \(length) for payload ")
    }
    return nil
}

#endif // _pointerBitWidth(_64)
