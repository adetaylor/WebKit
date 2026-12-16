// Copyright (C) 2016 Apple Inc. All rights reserved.
// Copyright (C) 2018 Yusuke Suzuki <yusukesuzuki@slowstart.org>.
// Copyright (C) 2023-2025 Apple Inc. All rights reserved.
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

/// Creates a fresh streaming parser state for `JSC::Wasm::StreamingParser`.
@_expose(Cxx)
func wasmStreamingParserCreate() -> WasmStreamingParserState {
    WasmStreamingParserState()
}

/// Feeds a chunk of WebAssembly binary bytes into `state`.
///
/// `bytes` is owned by the caller of `StreamingParser::addBytes` and remains allocated and unwritten for the
/// duration of this synchronous call. `UInt8` has no invalid bit patterns. `client` is a stack-local empty-base
/// noncopyable facade holding `StreamingParser&` (whose cross-call phase state persists across `addBytes`/`finalize`),
/// `Ref<ModuleInformation>`, `StreamingParserClient&`, and `SHA1&` for the call; nothing else reaches `client`
/// during the call, and its callbacks never re-enter `StreamingParser` or mutate `bytes`.
///
/// FIXME: Receive the bytes as a `Span` once a `std::span` parameter can become one safely (rdar://186723514).
@_expose(Cxx)
func wasmStreamingParserAddBytes(
    _ state: inout WasmStreamingParserState,
    _ client: inout JSC.Wasm.WasmStreamingClientFacade,
    _ bytes: JSC.Wasm.WasmByteSpan,
    _ isEndOfStream: Bool
) -> JSC.Wasm.WasmStreamingState {
    // Safety: the byte buffer stays allocated and unwritten for the call, as the comment above states.
    let span = unsafe Span<UInt8>(_unsafeCxxSpan: bytes)
    return state.addBytes(span, isEndOfStream: isEndOfStream, client: &client).cxxState
}

/// Signals end-of-stream to `state` and completes module validation.
///
/// `client` is a stack-local empty-base noncopyable facade whose state lives on the C++ caller's stack;
/// nothing else reaches `client` during this synchronous call.
@_expose(Cxx)
func wasmStreamingParserFinalize(
    _ state: inout WasmStreamingParserState,
    _ client: inout JSC.Wasm.WasmStreamingClientFacade
) -> JSC.Wasm.WasmStreamingState {
    state.finalize(client: &client).cxxState
}

/// Returns a cross-thread-safe copy of the parser's error message, or a null `WTF::String` if no error occurred.
@_expose(Cxx)
func wasmStreamingParserErrorMessage(_ state: borrowing WasmStreamingParserState) -> WTF.String {
    state.errorMessage()
}

/// Transitions `state` to a fatal error if it has not already failed.
@_expose(Cxx)
func wasmStreamingParserReportError(_ state: inout WasmStreamingParserState) {
    state.reportError()
}

// MARK: - WasmStreamingParserState

// The layout of the Wasm module is the following.
//
// Module:       [ Header ][ Section ]*
// Section:      [ ID ][ SizeOfPayload ][ Payload ]
// Code Section: [ ID ][ SizeOfPayload ][                   Payload of Code Section                   ]
//                                      [ NumberOfFunctions ]([ SizeOfFunction ][ PayloadOfFunction ])*
//
// Basically we can parse Wasm sections by repeatedly (1) reading the size of the payload, and (2) reading the payload based on the size read in (1).
// So this streaming parser handles Section as the unit for incremental parsing. The exception is the Code section. The Code section is large since it
// includes all the functions in the wasm module. Since we would like to compile each function and parse the Code section concurrently, the streaming
// parser specially handles the Code section. In the Code section, the streaming parser uses Function as the unit for incremental parsing.
@_expose(Cxx)
struct WasmStreamingParserState {
    fileprivate enum State: UInt8 {
        case moduleHeader = 0
        case sectionID = 1
        case sectionSize = 2
        case sectionPayload = 3
        case codeSectionSize = 4
        case functionSize = 5
        case functionPayload = 6
        case finished = 7
        case fatalError = 8

        var cxxState: JSC.Wasm.WasmStreamingState {
            switch self {
            case .moduleHeader:
                .ModuleHeader
            case .sectionID:
                .SectionID
            case .sectionSize:
                .SectionSize
            case .sectionPayload:
                .SectionPayload
            case .codeSectionSize:
                .CodeSectionSize
            case .functionSize:
                .FunctionSize
            case .functionPayload:
                .FunctionPayload
            case .finished:
                .Finished
            case .fatalError:
                .FatalError
            }
        }
    }

    private enum ConsumedSlice {
        case input(Range<Int>)
        case buffered(Range<Int>)
    }

    private enum VarUInt32Result {
        case value(UInt32, Int)
        case needMoreBytes
        case fatalError
    }

    private static let moduleHeaderSize = 8
    private static let sectionIDSize = 1
    private static let maxVarUInt32ByteLength = 5

    private struct StreamBuffer {
        var bytes: ContiguousArray<UInt8> = []
        var head: Int = 0

        @inline(always)
        var count: Int {
            // Structural invariant: 0 <= head <= bytes.count.
            bytes.count &- head
        }

        @inline(always)
        var isEmpty: Bool {
            head == bytes.count
        }

        @inline(always)
        mutating func dropFront(_ countToDrop: Int) {
            assert(countToDrop >= 0 && countToDrop <= count)
            // countToDrop <= bytes.count - head guarantees head + countToDrop <= bytes.count.
            head &+= countToDrop
            if head == bytes.count {
                head = 0
                bytes.removeAll(keepingCapacity: true)
            } else if head >= 4096 && head >= (bytes.count &>> 1) {
                let remaining = bytes.count &- head
                var span = bytes.mutableSpan
                var i = 0
                while i < remaining {
                    span[i] = span[head &+ i]
                    i &+= 1
                }
                bytes.removeLast(head)
                head = 0
            }
        }

        @inline(always)
        mutating func consume(
            _ input: Span<UInt8>,
            offsetInBytes: inout Int,
            requiredSize: Int
        ) -> ConsumedSlice? {
            if isEmpty {
                // offsetInBytes <= input.count by loop invariant.
                let bytesRemainingSize = input.count &- offsetInBytes
                if bytesRemainingSize < requiredSize {
                    appendBytes(input.extracting(offsetInBytes..<input.count), to: &bytes)
                    offsetInBytes = input.count
                    return nil
                }

                let start = offsetInBytes
                // bytesRemainingSize >= requiredSize guarantees start + requiredSize <= input.count.
                let end = start &+ requiredSize
                offsetInBytes = end
                return .input(start..<end)
            }

            let bufferedCount = count
            if bufferedCount >= requiredSize {
                let start = head
                // bufferedCount >= requiredSize guarantees head + requiredSize <= bytes.count.
                let end = start &+ requiredSize
                return .buffered(start..<end)
            }

            // offsetInBytes <= input.count by loop invariant.
            let bytesRemainingSize = input.count &- offsetInBytes
            // bufferedCount + bytesRemainingSize <= totalSize <= maxModuleSize (1 GiB).
            let totalDataSize = bufferedCount &+ bytesRemainingSize
            if totalDataSize < requiredSize {
                appendBytes(input.extracting(offsetInBytes..<input.count), to: &bytes)
                offsetInBytes = input.count
                return nil
            }

            // bufferedCount < requiredSize checked above, so requiredSize - bufferedCount is positive and <= bytesRemainingSize.
            let usedSize = requiredSize &- bufferedCount
            // usedSize <= bytesRemainingSize = input.count - offsetInBytes, so offsetInBytes + usedSize <= input.count.
            let sliceEnd = offsetInBytes &+ usedSize
            appendBytes(input.extracting(offsetInBytes..<sliceEnd), to: &bytes)
            offsetInBytes = sliceEnd
            let start = head
            // After appending usedSize bytes, bytes.count - head == requiredSize.
            let end = start &+ requiredSize
            return .buffered(start..<end)
        }

        mutating func consumeVarUInt32(
            _ input: Span<UInt8>,
            offsetInBytes: inout Int,
            isEndOfStream: Bool
        ) -> VarUInt32Result {
            // offsetInBytes <= input.count by loop invariant.
            let bytesRemainingSize = input.count &- offsetInBytes

            if isEmpty && bytesRemainingSize >= WasmStreamingParserState.maxVarUInt32ByteLength {
                // bytesRemainingSize >= maxVarUInt32ByteLength guarantees offsetInBytes + maxVarUInt32ByteLength <= input.count.
                let sliceEnd = offsetInBytes &+ WasmStreamingParserState.maxVarUInt32ByteLength
                var reader = WasmBinaryReader(source: input.extracting(offsetInBytes..<sliceEnd))
                guard let result = reader.parseVarUInt32() else {
                    return .fatalError
                }
                let consumedSize = reader.offset
                // consumedSize <= maxVarUInt32ByteLength <= bytesRemainingSize.
                offsetInBytes &+= consumedSize
                return .value(result, consumedSize)
            }

            let bufferedCount = count
            // bufferedCount + bytesRemainingSize <= totalSize <= maxModuleSize (1 GiB).
            let totalDataSize = bufferedCount &+ bytesRemainingSize
            if bufferedCount >= WasmStreamingParserState.maxVarUInt32ByteLength {
                // Enough bytes are already buffered.
            } else if totalDataSize >= WasmStreamingParserState.maxVarUInt32ByteLength {
                // bufferedCount < maxVarUInt32ByteLength checked above, and totalDataSize >= maxVarUInt32ByteLength
                // guarantees usedSize <= bytesRemainingSize = input.count - offsetInBytes.
                let usedSize = WasmStreamingParserState.maxVarUInt32ByteLength &- bufferedCount
                let sliceEnd = offsetInBytes &+ usedSize
                appendBytes(input.extracting(offsetInBytes..<sliceEnd), to: &bytes)
                offsetInBytes = sliceEnd
            } else {
                appendBytes(input.extracting(offsetInBytes..<input.count), to: &bytes)
                offsetInBytes = input.count
                // If the given bytes are the end of the stream, we try to parse VarUInt32
                // with the current remaining data since VarUInt32 may not require `maxSize`.
                if !isEndOfStream {
                    return .needMoreBytes
                }
            }

            var reader = WasmBinaryReader(source: bytes.span.extracting(head..<bytes.count))
            guard let result = reader.parseVarUInt32() else {
                return .fatalError
            }
            let consumedSize = reader.offset
            dropFront(consumedSize)
            return .value(result, consumedSize)
        }
    }

    private struct Core {
        let config: JSC.Wasm.WasmParserConfig = JSC.Wasm.wasmParserConfig()
        var errorMessageStorage: Swift.String? = nil

        var totalSize: Int = 0
        var totalSizeOverflowed: Bool = false
        var offset: Int = 0
        var nextOffset: Int = 0
        var codeOffset: Int = 0

        var sectionLength: UInt32 = 0

        var functionCount: UInt32 = 0
        var functionIndex: UInt32 = 0

        var functionSize: UInt32 = 0
        var totalFunctionSize: Int = 0

        var state: State = .moduleHeader
        var section: JSC.Wasm.WasmSection = .Begin
        var previousKnownSection: JSC.Wasm.WasmSection = .Begin

        func errorMessage() -> WTF.String {
            guard let text = errorMessageStorage else {
                return WTF.String()
            }
            return makeWTFString(text)
        }

        mutating func reportError() {
            moveToStateIfNotFailed(failOnState(.fatalError))
        }

        // MARK: - Section and Header Parsing

        mutating func parseModuleHeader(_ data: Span<UInt8>) -> State {
            assert(data.count == WasmStreamingParserState.moduleHeaderSize)
            var reader = WasmBinaryReader(source: data)
            guard let b0 = reader.parseUInt8(),
                let b1 = reader.parseUInt8(),
                let b2 = reader.parseUInt8(),
                let b3 = reader.parseUInt8(),
                b0 == 0x00,
                b1 == 0x61,
                b2 == 0x73,
                b3 == 0x6D
            else {
                return fail("module doesn't start with '\\0asm'")
            }

            guard let versionNumber = reader.parseUInt32() else {
                return fail("module doesn't start with '\\0asm'")
            }
            let expectedVersion = config.expectedVersionNumber
            if versionNumber != expectedVersion {
                return fail("unexpected version number \(versionNumber) expected \(expectedVersion)")
            }

            return .sectionID
        }

        mutating func parseSectionID(_ data: Span<UInt8>) -> State {
            assert(data.count == WasmStreamingParserState.sectionIDSize)
            var reader = WasmBinaryReader(source: data)
            guard let sectionByte = reader.parseUInt7() else {
                return fail("can't get section byte")
            }

            guard let decodedSection = JSC.Wasm.WasmSection.decode(sectionByte) else {
                return fail("invalid section")
            }
            assert(decodedSection != .Begin)

            if !JSC.Wasm.WasmSection.validateOrder(previousKnown: previousKnownSection, next: decodedSection) {
                return fail("invalid section order, \(previousKnownSection.sectionName) followed by \(decodedSection.sectionName)")
            }

            section = decodedSection
            if decodedSection.isKnown {
                previousKnownSection = decodedSection
            }

            return .sectionSize
        }

        mutating func parseSectionSize(_ sectionLength: UInt32) -> State {
            self.sectionLength = sectionLength
            if section == .Code {
                return .codeSectionSize
            }
            return .sectionPayload
        }

        mutating func parseCodeSectionSize(
            _ functionCount: UInt32,
            client: inout JSC.Wasm.WasmStreamingClientFacade
        ) -> State {
            client.setCodeSectionSize(sectionLength)
            self.functionCount = functionCount
            functionIndex = 0
            codeOffset = offset

            if functionCount == UInt32.max {
                return fail("Code section's count is too big \(functionCount)")
            }

            let declaredFunctionsCount = client.functionCount()
            if functionCount != declaredFunctionsCount {
                return fail("Code section count \(functionCount) exceeds the declared number of functions \(declaredFunctionsCount)")
            }

            if functionIndex == self.functionCount {
                // codeOffset <= maxModuleSize (1 GiB) and sectionLength <= UInt32.max, so their UInt64 sum cannot overflow.
                if (UInt64(codeOffset) &+ UInt64(sectionLength)) != UInt64(nextOffset) {
                    return fail("parsing ended before the end of \(section.sectionName) section")
                }
                if !client.didReceiveSectionData(section) {
                    return .fatalError
                }
                return .sectionID
            }

            return .functionSize
        }

        mutating func parseFunctionSize(
            _ functionSize: UInt32,
            client: inout JSC.Wasm.WasmStreamingClientFacade
        ) -> State {
            self.functionSize = functionSize
            if UInt64(functionSize) > UInt64(config.maxFunctionSize) {
                return fail("Code function's size \(functionSize) is too big")
            }
            if functionSize < config.inliningSmallFunctionThreshold {
                client.incrementSmallFunctionCount()
            }
            return .functionPayload
        }

        mutating func parseFunctionPayload(
            _ data: Span<UInt8>,
            client: inout JSC.Wasm.WasmStreamingClientFacade
        ) -> State {
            let functionSizeInt = Int(functionSize)
            // offset <= maxModuleSize (1 GiB) and functionSize <= maxFunctionSize, so offset + functionSize cannot overflow.
            let functionEnd = offset &+ functionSizeInt
            let received = withNonNullCxxSpan(data) { dataArg in
                client.didReceiveFunctionData(functionIndex, offset, functionEnd, dataArg)
            }
            if !received {
                return .fatalError
            }

            // functionIndex < functionCount < UInt32.max.
            functionIndex &+= 1
            // totalFunctionSize <= maxModuleSize (1 GiB).
            totalFunctionSize &+= functionSizeInt

            if functionIndex == functionCount {
                client.setTotalFunctionSize(totalFunctionSize)
                // codeOffset <= maxModuleSize (1 GiB) and sectionLength <= UInt32.max, so their UInt64 sum cannot overflow.
                if (UInt64(codeOffset) &+ UInt64(sectionLength)) != UInt64(functionEnd) {
                    return fail("parsing ended before the end of \(section.sectionName) section")
                }
                if !client.didReceiveSectionData(section) {
                    return .fatalError
                }
                return .sectionID
            }

            return .functionSize
        }

        mutating func parseSectionPayload(
            _ data: Span<UInt8>,
            client: inout JSC.Wasm.WasmStreamingClientFacade
        ) -> State {
            if section == .Begin {
                preconditionFailure()
            }

            client.beginSection(section)

            let parsedOffset: Int
            switch parseWasmSection(section, source: data, offsetInSource: offset, client: &client) {
            case .success(let offsetOut):
                parsedOffset = offsetOut
            case .failure(let error):
                client.markFailed()
                errorMessageStorage = error
                return .fatalError
            }

            if data.count != parsedOffset {
                client.markFailed()
                return fail("parsing ended before the end of \(section.sectionName) section")
            }

            if !client.didReceiveSectionData(section) {
                return .fatalError
            }

            return .sectionID
        }

        // MARK: - Error Handling

        mutating func moveToStateIfNotFailed(_ nextState: State) {
            if state != .fatalError {
                state = nextState
            }
        }

        @inline(never)
        mutating func fail(_ message: Swift.String) -> State {
            errorMessageStorage = "WebAssembly.Module doesn't parse at byte \(offset): \(message)"
            return .fatalError
        }

        mutating func failOnState(_: State) -> State {
            switch state {
            case .moduleHeader:
                fail("expected a module of at least \(WasmStreamingParserState.moduleHeaderSize) bytes")
            case .sectionID:
                fail("can't get section byte")
            case .sectionSize:
                fail("can't get \(section.sectionName) section's length")
            case .sectionPayload:
                fail("\(section.sectionName) section of size \(sectionLength) would overflow Module's size")
            case .codeSectionSize:
                fail("can't get Code section's count")
            case .functionSize:
                fail("can't get \(functionIndex)th Code function's size")
            case .functionPayload:
                fail("Code function's size \(functionSize) exceeds the module's remaining size")
            case .finished, .fatalError:
                state
            }
        }
    }

    private struct Storage {
        var buffer = StreamBuffer()
        var core = Core()
    }

    private var storage = Storage()

    fileprivate init() {}

    fileprivate func errorMessage() -> WTF.String {
        storage.core.errorMessage()
    }

    fileprivate mutating func reportError() {
        storage.core.reportError()
    }

    fileprivate mutating func addBytes(
        _ bytes: Span<UInt8>,
        isEndOfStream: Bool,
        client: inout JSC.Wasm.WasmStreamingClientFacade
    ) -> State {
        Self.runAddBytes(storage: &storage, bytes: bytes, isEndOfStream: isEndOfStream, client: &client)
    }

    private static func runAddBytes(
        storage: inout Storage,
        bytes: Span<UInt8>,
        isEndOfStream: Bool,
        client: inout JSC.Wasm.WasmStreamingClientFacade
    ) -> State {
        runAddBytesImpl(buffer: &storage.buffer, core: &storage.core, bytes: bytes, isEndOfStream: isEndOfStream, client: &client)
    }

    private static func runAddBytesImpl(
        buffer: inout StreamBuffer,
        core: inout Core,
        bytes: Span<UInt8>,
        isEndOfStream: Bool,
        client: inout JSC.Wasm.WasmStreamingClientFacade
    ) -> State {
        if core.state == .fatalError {
            return core.state
        }

        let (newTotalSize, didOverflow) = core.totalSize.addingReportingOverflow(bytes.count)
        core.totalSize = newTotalSize
        if didOverflow {
            core.totalSizeOverflowed = true
        }
        let maxModuleSize = core.config.maxModuleSize
        if core.totalSizeOverflowed || core.totalSize > maxModuleSize {
            core.state = core.fail("module size is too large, maximum \(maxModuleSize)")
            return core.state
        }

        if !bytes.isEmpty && core.config.useEagerModuleHashing {
            client.addHashBytes(bytes)
        }

        var offsetInBytes = 0
        while true {
            assert(offsetInBytes <= bytes.count)
            switch core.state {
            case .moduleHeader:
                guard let consumed = buffer.consume(bytes, offsetInBytes: &offsetInBytes, requiredSize: Self.moduleHeaderSize) else {
                    return core.state
                }
                // nextOffset <= totalSize <= maxModuleSize (1 GiB).
                core.nextOffset &+= Self.moduleHeaderSize
                switch consumed {
                case .input(let range):
                    core.state = core.parseModuleHeader(bytes.extracting(range))
                case .buffered(let range):
                    core.state = core.parseModuleHeader(buffer.bytes.span.extracting(range))
                    buffer.dropFront(range.count)
                }

            case .sectionID:
                guard let consumed = buffer.consume(bytes, offsetInBytes: &offsetInBytes, requiredSize: Self.sectionIDSize) else {
                    return core.state
                }
                // nextOffset <= totalSize <= maxModuleSize (1 GiB).
                core.nextOffset &+= Self.sectionIDSize
                switch consumed {
                case .input(let range):
                    core.state = core.parseSectionID(bytes.extracting(range))
                case .buffered(let range):
                    core.state = core.parseSectionID(buffer.bytes.span.extracting(range))
                    buffer.dropFront(range.count)
                }

            case .sectionSize:
                switch buffer.consumeVarUInt32(bytes, offsetInBytes: &offsetInBytes, isEndOfStream: isEndOfStream) {
                case .value(let value, let consumedSize):
                    // nextOffset <= totalSize <= maxModuleSize (1 GiB).
                    core.nextOffset &+= consumedSize
                    core.state = core.parseSectionSize(value)
                case .fatalError:
                    core.state = core.failOnState(core.state)
                    return core.state
                case .needMoreBytes:
                    return core.state
                }

            case .sectionPayload:
                guard let requiredSize = Int(exactly: core.sectionLength) else {
                    core.state = core.failOnState(.sectionPayload)
                    return core.state
                }
                guard let consumed = buffer.consume(bytes, offsetInBytes: &offsetInBytes, requiredSize: requiredSize) else {
                    return core.state
                }
                // nextOffset <= totalSize <= maxModuleSize (1 GiB).
                core.nextOffset &+= requiredSize
                switch consumed {
                case .input(let range):
                    core.state = core.parseSectionPayload(bytes.extracting(range), client: &client)
                case .buffered(let range):
                    core.state = core.parseSectionPayload(buffer.bytes.span.extracting(range), client: &client)
                    buffer.dropFront(range.count)
                }

            case .codeSectionSize:
                switch buffer.consumeVarUInt32(bytes, offsetInBytes: &offsetInBytes, isEndOfStream: isEndOfStream) {
                case .value(let value, let consumedSize):
                    // nextOffset <= totalSize <= maxModuleSize (1 GiB).
                    core.nextOffset &+= consumedSize
                    core.state = core.parseCodeSectionSize(value, client: &client)
                case .fatalError:
                    core.state = core.failOnState(core.state)
                    return core.state
                case .needMoreBytes:
                    return core.state
                }

            case .functionSize:
                switch buffer.consumeVarUInt32(bytes, offsetInBytes: &offsetInBytes, isEndOfStream: isEndOfStream) {
                case .value(let value, let consumedSize):
                    // nextOffset <= totalSize <= maxModuleSize (1 GiB).
                    core.nextOffset &+= consumedSize
                    core.state = core.parseFunctionSize(value, client: &client)
                case .fatalError:
                    core.state = core.failOnState(core.state)
                    return core.state
                case .needMoreBytes:
                    return core.state
                }

            case .functionPayload:
                guard let requiredSize = Int(exactly: core.functionSize) else {
                    core.state = core.failOnState(.functionPayload)
                    return core.state
                }
                guard let consumed = buffer.consume(bytes, offsetInBytes: &offsetInBytes, requiredSize: requiredSize) else {
                    return core.state
                }
                // nextOffset <= totalSize <= maxModuleSize (1 GiB).
                core.nextOffset &+= requiredSize
                switch consumed {
                case .input(let range):
                    core.state = core.parseFunctionPayload(bytes.extracting(range), client: &client)
                case .buffered(let range):
                    core.state = core.parseFunctionPayload(buffer.bytes.span.extracting(range), client: &client)
                    buffer.dropFront(range.count)
                }

            case .finished, .fatalError:
                return core.state
            }

            core.offset = core.nextOffset
        }
    }

    fileprivate mutating func finalize(
        client: inout JSC.Wasm.WasmStreamingClientFacade
    ) -> State {
        _ = Self.runAddBytes(storage: &storage, bytes: Span<UInt8>(), isEndOfStream: true, client: &client)

        switch storage.core.state {
        case .moduleHeader,
            .sectionSize,
            .sectionPayload,
            .codeSectionSize,
            .functionSize,
            .functionPayload:
            storage.core.state = storage.core.failOnState(storage.core.state)

        case .finished, .fatalError:
            break

        case .sectionID:
            let declaredFunctionsCount = client.functionCount()
            if storage.core.functionIndex != declaredFunctionsCount {
                storage.core.state = storage.core.fail(
                    "Number of functions parsed (\(storage.core.functionCount)) does not match the number of declared functions (\(declaredFunctionsCount))"
                )
                break
            }

            if let expectedDataSegments = client.numberOfDataSegments() {
                let actualDataSegments = client.dataCount()
                if UInt64(actualDataSegments) != UInt64(expectedDataSegments) {
                    storage.core.state = storage.core.fail(
                        "Data section's count \(actualDataSegments) is different from Data Count section's count \(expectedDataSegments)"
                    )
                    break
                }
            }

            if storage.buffer.isEmpty {
                storage.core.state = .finished
                client.didFinishParsing()
            } else {
                storage.core.state = storage.core.failOnState(.sectionID)
            }
        }

        return storage.core.state
    }
}

extension WasmStreamingParserState: CustomReflectable {
    var customMirror: Mirror {
        Mirror(self, children: [])
    }
}

// MARK: - Helpers

@inline(always)
private func appendBytes(_ span: Span<UInt8>, to buffer: inout ContiguousArray<UInt8>) {
    let count = span.count
    if count == 0 {
        return
    }
    if count == 1 {
        buffer.append(span[0])
        return
    }
    let oldCount = buffer.count
    // buffer.count + count <= maxModuleSize (1 GiB) because totalSize <= maxModuleSize.
    let newCount = oldCount &+ count
    if buffer.capacity < newCount {
        // buffer.capacity <= maxModuleSize * 2 (2 GiB), so doubling cannot overflow 64-bit Int.
        let doubled = buffer.capacity &* 2
        buffer.reserveCapacity(newCount > doubled ? newCount : doubled)
    }
    buffer.append(addingCapacity: count) { out in
        var i = 0
        while i < count {
            out.append(span[i])
            i &+= 1
        }
    }
}

extension JSC.Wasm.WasmSection {
    fileprivate var orderingNumber: UInt8 {
        switch self {
        case .Begin:
            0
        case .Type:
            1
        case .Import:
            2
        case .Function:
            3
        case .Table:
            4
        case .Memory:
            5
        case .Exception:
            6
        case .Global:
            7
        case .Export:
            8
        case .Start:
            9
        case .Element:
            10
        case .DataCount:
            11
        case .Code:
            12
        case .Data:
            13
        case .Custom:
            14
        @unknown default:
            rawValue
        }
    }

    fileprivate var isKnown: Bool {
        switch self {
        case .Type,
            .Import,
            .Function,
            .Table,
            .Memory,
            .Global,
            .Export,
            .Start,
            .Element,
            .Code,
            .Data,
            .DataCount,
            .Exception:
            true
        case .Begin, .Custom:
            false
        @unknown default:
            false
        }
    }

    fileprivate var sectionName: Swift.String {
        switch self {
        case .Begin:
            "Begin"
        case .Custom:
            "Custom"
        case .Type:
            "Type"
        case .Import:
            "Import"
        case .Function:
            "Function"
        case .Table:
            "Table"
        case .Memory:
            "Memory"
        case .Global:
            "Global"
        case .Export:
            "Export"
        case .Start:
            "Start"
        case .Element:
            "Element"
        case .Code:
            "Code"
        case .Data:
            "Data"
        case .DataCount:
            "DataCount"
        case .Exception:
            "Exception"
        @unknown default:
            ""
        }
    }

    fileprivate static func decode(_ sectionByte: UInt8) -> Self? {
        switch sectionByte {
        case 0:
            .Custom
        case 1:
            .Type
        case 2:
            .Import
        case 3:
            .Function
        case 4:
            .Table
        case 5:
            .Memory
        case 6:
            .Global
        case 7:
            .Export
        case 8:
            .Start
        case 9:
            .Element
        case 10:
            .Code
        case 11:
            .Data
        case 12:
            .DataCount
        case 13:
            .Exception
        default:
            nil
        }
    }

    fileprivate static func validateOrder(previousKnown: Self, next: Self) -> Bool {
        assert(previousKnown.isKnown || previousKnown == .Begin)
        return previousKnown.orderingNumber < next.orderingNumber
    }
}

extension JSC.Wasm.WasmParserConfig {
    var expectedVersionNumber: UInt32 { 1 }
    var maxModuleSize: Int { 1024 * 1024 * 1024 }
    var maxFunctionSize: Int { 7_654_321 }
    var maxTypes: Int { 1_000_000 }
    var maxFunctionParams: Int { 1_000 }
    var maxFunctionReturns: Int { 1_000 }
    var maxStructFieldCount: Int { 10_000 }
    var maxRecursionGroupCount: Int { 1_000_000 }
    var maxNumberOfRecursionGroups: Int { 1_000_000 }
    var maxSubtypeSupertypeCount: Int { 1 }
    var maxSubtypeDepth: Int { 63 }
    var maxImports: Int { 1_000_000 }
    var maxFunctions: Int { 1_000_000 }
    var maxTables: UInt32 { 100_000 }
    var maxMemories: Int { 100 }
    var maxGlobals: Int { 1_000_000 }
    var maxExports: Int { 1_000_000 }
    var maxTableEntries: Int { 10_000_000 }
    var maxDataSegments: Int { 100_000 }
    var maxExceptions: Int { 1_000_000 }
    var maxArrayNewFixedArgs: Int { 10_000 }
    var useEagerModuleHashing: Bool { (optionFlags & (1 << 0)) != 0 }
    var dumpWarnings: Bool { (optionFlags & (1 << 1)) != 0 }
    var useFaultSignalHandler: Bool { (optionFlags & (1 << 2)) != 0 }
    var useMemory64: Bool { (optionFlags & (1 << 3)) != 0 }
    var useMultiMemory: Bool { (optionFlags & (1 << 4)) != 0 }
    var useSIMD: Bool { (optionFlags & (1 << 5)) != 0 }
    var useRelaxedSIMD: Bool { (optionFlags & (1 << 6)) != 0 }
    var hasB3JIT: Bool { (optionFlags & (1 << 7)) != 0 }
}

func wasmIsDefaultableType(_ type: JSC.Wasm.WasmType) -> Bool {
    type.kind != WasmTypeKind.reference.rawValue
}

func wasmIsValueType(_ type: JSC.Wasm.WasmType, useSIMD: Bool) -> Bool {
    switch type.kind {
    case WasmTypeKind.i32.rawValue, WasmTypeKind.i64.rawValue, WasmTypeKind.f32.rawValue, WasmTypeKind.f64.rawValue:
        return true
    case WasmTypeKind.reference.rawValue, WasmTypeKind.refNull.rawValue:
        return type.index != 0
    case WasmTypeKind.v128.rawValue:
        return useSIMD
    default:
        return false
    }
}

extension JSC.Wasm.WasmStreamingClientFacade {
    mutating func typeCount() -> UInt32 { moduleCounts().typeCount }
    mutating func functionCount() -> UInt32 { moduleCounts().functionCount }
    mutating func functionIndexSpaceSize() -> Int { moduleCounts().functionIndexSpaceSize }
    mutating func tableCount() -> UInt32 { moduleCounts().tableCount }
    mutating func memoryCount() -> UInt32 { moduleCounts().memoryCount }
    mutating func globalCount() -> UInt32 { moduleCounts().globalCount }
    mutating func firstInternalGlobal() -> UInt32 { moduleCounts().firstInternalGlobal }
    mutating func dataCount() -> Int { moduleCounts().dataCount }
    mutating func numberOfDataSegments() -> UInt32? {
        let counts = moduleCounts()
        return counts.hasNumberOfDataSegments ? counts.numberOfDataSegments : nil
    }
    mutating func exceptionIndexSpaceSize() -> Int { moduleCounts().exceptionIndexSpaceSize }
    mutating func customSectionCount() -> UInt32 { moduleCounts().customSectionCount }

    mutating func rttKind(_ typeIndex: UInt32) -> JSC.Wasm.WasmRTTKind { queryType(typeIndex, false).kind }
    mutating func rttReturnsVoid(_ typeIndex: UInt32) -> Bool { queryType(typeIndex, false).returnsVoid }
    mutating func rttTypeIndex(_ typeIndex: UInt32) -> UInt64 { queryType(typeIndex, false).typeIndex }
    mutating func functionRTTKind(_ idx: UInt32) -> JSC.Wasm.WasmRTTKind { queryType(idx, true).kind }
    mutating func functionRTTArgumentCount(_ idx: UInt32) -> UInt32 { queryType(idx, true).count }
    mutating func functionRTTReturnsVoid(_ idx: UInt32) -> Bool { queryType(idx, true).returnsVoid }
    mutating func functionRTTTypeIndex(_ idx: UInt32) -> UInt64 { queryType(idx, true).typeIndex }
    mutating func structFieldCount(_ typeIndex: UInt32) -> UInt32 { queryType(typeIndex, false).count }

    mutating func structFieldUnpackedType(_ typeIndex: UInt32, _ fieldIndex: UInt32) -> JSC.Wasm.WasmType {
        querySlot(.StructField, typeIndex, fieldIndex).type
    }
    mutating func structFieldIsDefaultable(_ typeIndex: UInt32, _ fieldIndex: UInt32) -> Bool {
        querySlot(.StructField, typeIndex, fieldIndex).flag
    }
    mutating func arrayElementUnpackedType(_ typeIndex: UInt32) -> JSC.Wasm.WasmType { querySlot(.ArrayElement, typeIndex, 0).type }
    mutating func arrayElementIsDefaultable(_ typeIndex: UInt32) -> Bool { querySlot(.ArrayElement, typeIndex, 0).flag }
    mutating func globalIsImmutable(_ index: UInt32) -> Bool { querySlot(.Global, index, 0).flag }
    mutating func globalType(_ index: UInt32) -> JSC.Wasm.WasmType { querySlot(.Global, index, 0).type }
    mutating func tableIs64Bit(_ index: UInt32) -> Bool { querySlot(.Table, index, 0).flag }
    mutating func tableWasmType(_ index: UInt32) -> JSC.Wasm.WasmType { querySlot(.Table, index, 0).type }
    mutating func memoryIs64Bit(_ index: UInt32) -> Bool { querySlot(.Memory, index, 0).flag }

    mutating func appendImportFunctionSignature(_ typeIndex: UInt32) -> UInt32 { mutateU32(.AppendImportFunctionSignature, typeIndex) }
    mutating func appendImportExceptionSignature(_ typeIndex: UInt32) -> UInt32 { mutateU32(.AppendImportExceptionSignature, typeIndex) }
    mutating func appendInternalExceptionSignature(_ typeIndex: UInt32) { _ = mutateU32(.AppendInternalExceptionSignature, typeIndex) }
    mutating func setFirstInternalGlobal(_ count: UInt32) { _ = mutateU32(.SetFirstInternalGlobal, count) }
    mutating func setStartFunctionIndexSpace(_ idx: UInt32) { _ = mutateU32(.SetStartFunctionIndexSpace, idx) }
    mutating func setNumberOfDataSegments(_ count: UInt32) { _ = mutateU32(.SetNumberOfDataSegments, count) }
    mutating func addDeclaredFunction(_ idx: UInt32) { _ = mutateU32(.AddDeclaredFunction, idx) }
    mutating func addDeclaredException(_ idx: UInt32) { _ = mutateU32(.AddDeclaredException, idx) }
    mutating func markGlobalPortableIfMutable(_ idx: UInt32) { _ = mutateU32(.MarkGlobalPortableIfMutable, idx) }
    mutating func setCodeSectionSize(_ size: UInt32) { _ = mutateU32(.SetCodeSectionSize, size) }
    mutating func incrementSmallFunctionCount() { _ = mutateU32(.IncrementSmallFunctionCount, 0) }
    mutating func setTotalFunctionSize(_ size: Int) { _ = mutateU32(.SetTotalFunctionSize, UInt32(size)) }
    mutating func setHasGCObjectTypes() { _ = mutateU32(.SetHasGCObjectTypes, 0) }

    mutating func appendImportedGlobal(_ type: JSC.Wasm.WasmType, _ isMutable: Bool) -> UInt32 {
        appendGlobal(type, isMutable, true, .FromExpression, false, 0, 0)
    }
    mutating func appendDefinedGlobal(
        _ type: JSC.Wasm.WasmType,
        _ isMutable: Bool,
        _ initType: JSC.Wasm.WasmGlobalInitType,
        _ isVector: Bool,
        _ bitsOrLow: UInt64,
        _ vectorHigh: UInt64
    ) {
        _ = appendGlobal(type, isMutable, false, initType, isVector, bitsOrLow, vectorHigh)
    }

    mutating func prepareNameSection() -> Bool {
        withNonNullCxxSpan(Span<UInt8>()) { emptySpan in
            setCustomNameBytes(0, emptySpan)
        }
    }
    mutating func setNameSectionModuleName(_ bytes: Span<UInt8>) -> Bool { setCustomNameBytes(1, bytes) }
    mutating func commitNameSection() {
        withNonNullCxxSpan(Span<UInt8>()) { emptySpan in
            _ = setCustomNameBytes(2, emptySpan)
        }
    }
    mutating func setSourceMappingURL(_ bytes: Span<UInt8>) -> Bool { setCustomNameBytes(3, bytes) }
}

#endif // _pointerBitWidth(_64)
