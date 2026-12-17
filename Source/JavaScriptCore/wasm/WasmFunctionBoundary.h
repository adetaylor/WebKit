/*
 * Copyright (C) 2016-2026 Apple Inc. All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. ``AS IS'' AND ANY
 * EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
 * BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
 * CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
 * SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
 * INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
 * CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
 * THE POSSIBILITY OF SUCH DAMAGE.
 */

// C++ boundary types and empty-base facade imported by the Swift WebAssembly function body parser.

#pragma once

#include <wtf/Platform.h>

#if ENABLE(WEBASSEMBLY)

#include <cstddef>
#include <cstdint>
#include <span>
#include <type_traits>
#include <wtf/Assertions.h>
#include <wtf/Compiler.h>
#include <wtf/SwiftBridging.h>

namespace JSC::Wasm {

// FIXME: (rdar://186723514) Receive bytes as a Span once Swift can take a std::span safely.
using WasmFunctionByteSpan = std::span<const uint8_t>;

// Context and option flags passed by value at function-parser entry.
enum WasmFunctionContextFlags : uint32_t {
    WasmFunctionContextFlagNone = 0,
    WasmFunctionContextFlagShouldFuseBranchCompare = 1u << 0,
    WasmFunctionContextFlagValidateFunctionBodySize = 1u << 2,
    WasmFunctionContextFlagUseWasmSIMD = 1u << 4,
    WasmFunctionContextFlagUseWasmTailCalls = 1u << 5,
    WasmFunctionContextFlagUseWasmWideArithmetic = 1u << 6,
    WasmFunctionContextFlagDumpOpcodeStatistics = 1u << 7,
    WasmFunctionContextFlagCrashOnFailedValidate = 1u << 8,
    WasmFunctionContextFlagHasB3JIT = 1u << 9,
    WasmFunctionContextFlagUseWasmRelaxedSIMD = 1u << 10,
    WasmFunctionContextFlagMemory0Is64 = 1u << 11,
    WasmFunctionContextFlagSigIsFunction = 1u << 12,
    WasmFunctionContextFlagSigHasV128 = 1u << 13,
    WasmFunctionContextFlagSigHasReturnedV128 = 1u << 14,
};

// Snapshot of read-only module counts and flags passed by value to Swift at entry.
struct WasmFunctionContextInfo {
    uint32_t flags;
    uint32_t typeCount;
    uint32_t tableCount;
    uint32_t memoryCount;
    uint32_t globalCount;
    uint32_t functionIndexSpaceSize;
    uint32_t exceptionIndexSpaceSize;
    uint32_t elementCount;
    uint32_t dataSegmentsCount;
    uint32_t maxFunctionLocals;
    uint32_t maxArrayNewFixedArgs;
    uint32_t functionSignatureArgumentCount;
    uint32_t functionSignatureReturnCount;
};

static_assert(std::is_trivially_copyable_v<WasmFunctionContextInfo>);

// Pointer-free value-type descriptor mirroring JSC::Wasm::Type without exposing internal C++ headers or raw RTT pointers.
// Concrete RTT pointers are interned per sink in WasmFunctionSinkState::m_rttHandles and referenced by 1-based rttHandle.
struct WasmTypeInfo {
    int8_t kind; // TypeKind (-1..-5, -28 Ref, -29 RefNull, -64 Void)
    int8_t heapKind; // 0 unless abstract heap ref/ref_null (-12..-23)
    uint16_t reserved; // 0
    uint32_t rttHandle; // 0 unless concrete ref/ref_null; 1-based index into WasmFunctionSinkState::m_rttHandles
};

static_assert(sizeof(WasmTypeInfo) == 8);
static_assert(std::is_trivially_copyable_v<WasmTypeInfo>);

// Table metadata returned by value for table.* and call_indirect validation.
struct WasmTableInfo {
    WasmTypeInfo wasmType;
    uint8_t is64Bit;
    uint8_t isFuncref;
    uint8_t reserved[2];
};

static_assert(std::is_trivially_copyable_v<WasmTableInfo>);

// Global metadata returned by value for global.get / global.set validation.
struct WasmGlobalInfo {
    WasmTypeInfo type;
    uint8_t isMutable;
    uint8_t bindingMode;
    uint8_t reserved[2];
};

static_assert(std::is_trivially_copyable_v<WasmGlobalInfo>);

enum class WasmPackedType : uint8_t {
    None = 0,
    I8 = 1,
    I16 = 2,
};

// Struct field or array element metadata returned by value for GC op validation.
// status: 0=ok, 1=wrongRTTKind, 2=fieldOutOfBounds.
struct WasmFieldInfo {
    WasmTypeInfo unpackedType;
    WasmPackedType packedKind;
    uint8_t isMutable;
    uint8_t isDefaultable;
    uint8_t status;
    uint32_t rttHandle;
};

static_assert(sizeof(WasmFieldInfo) == 16);
static_assert(std::is_trivially_copyable_v<WasmFieldInfo>);

// RTT kind discriminants matching JSC::Wasm::RTTKind.
enum class WasmFunctionRTTKind : uint8_t {
    Function = 0,
    Struct = 1,
    Array = 2,
};

struct WasmFunctionRTTSummary {
    WasmFunctionRTTKind kind;
    uint8_t hasReturnedV128;
    uint16_t reserved;
    uint32_t handle;
    uint32_t countA;
    uint32_t countB;
};

static_assert(std::is_trivially_copyable_v<WasmFunctionRTTSummary>);

// Event flags stored in WasmParsedEvent::flags (bits 0..7 hold the primary OpType byte).
enum WasmEventFlags : uint16_t {
    WasmEventFlagOpcodeMask = 0x00FF,
    WasmEventFlagCallWill = 0x0100,
    WasmEventFlagCallDid = 0x0200,
    WasmEventFlagCallWillExt = 0x0400,
    WasmEventFlagUnreachable = 0x0800,
};

// Discriminant for validated function-body events emitted by Swift and replayed by FunctionParser<Context>.
enum class WasmEventKind : uint16_t {
    // Setup and lifecycle
    NotifyUsesSIMD = 0,
    AddArguments = 1,
    AddLocal = 2,
    DidFinishParsingLocals = 3,
    AddTopLevel = 4,
    EndTopLevel = 5,

    // Scalar, constants, and stack ops
    UnaryOp = 16,
    BinaryOp = 17,
    FusedUnaryBranchCompare = 18,
    FusedUnaryIfCompare = 19,
    FusedBinaryBranchCompare = 20,
    FusedBinaryIfCompare = 21,
    Const = 22,
    Select = 26,
    AnnotatedSelect = 27,
    Drop = 28,
    Nop = 29,

    // Locals and globals
    GetLocal = 30,
    SetLocal = 31,
    TeeLocal = 32,
    GetGlobal = 33,
    SetGlobal = 34,

    // Memory and bulk memory
    Load = 35,
    Store = 36,
    GrowMemory = 37,
    CurrentMemory = 38,
    MemoryFill = 39,
    MemoryCopy = 40,
    MemoryInit = 41,
    DataDrop = 42,
    TruncSaturated = 43,

    // Wide arithmetic (0xFC)
    WideArithmetic = 44,

    // Tables
    TableGet = 48,
    TableSet = 49,
    TableInit = 50,
    ElemDrop = 51,
    TableSize = 52,
    TableGrow = 53,
    TableFill = 54,
    TableCopy = 55,

    // Reference ops
    RefNull = 56,
    RefIsNull = 57,
    RefFunc = 58,
    RefAsNonNull = 59,
    BrOnNull = 60,
    BrOnNonNull = 61,
    RefEq = 62,

    // Calls and tail calls
    Call = 63,
    TailCall = 64,
    CallIndirect = 65,
    TailCallIndirect = 66,
    CallRef = 67,
    TailCallRef = 68,

    // Structured control flow and exceptions
    Block = 69,
    Loop = 70,
    If = 71,
    Else = 72,
    End = 73,
    Br = 74,
    BrIf = 75,
    BrTable = 76,
    Return = 77,
    Unreachable = 78,
    Try = 79,
    Catch = 80,
    CatchAll = 81,
    TryTable = 82,
    Delegate = 83,
    Throw = 84,
    ThrowRef = 85,
    Rethrow = 86,

    // Unreachable-mode control transitions
    UnreachableNoOp = 87,
    ElseToUnreachable = 88,
    CatchToUnreachable = 89,
    CatchAllToUnreachable = 90,
    DelegateToUnreachable = 91,
    EndToUnreachable = 92,

    // Atomics (0xFE)
    AtomicLoad = 96,
    AtomicStore = 97,
    AtomicBinaryRMW = 98,
    AtomicCompareExchange = 99,
    AtomicWait = 100,
    AtomicNotify = 101,
    AtomicFence = 102,

    // SIMD (0xFD)
    SIMDOp = 103,
    SIMDConst = 104,
    SIMDShuffle = 105,

    // GC (0xFB)
    RefI31 = 109,
    I31Get = 110,
    ArrayNew = 112,
    ArrayNewDefault = 113,
    ArrayNewFixed = 114,
    ArrayNewData = 115,
    ArrayNewElem = 116,
    ArrayGet = 117,
    ArraySet = 118,
    ArrayLen = 119,
    ArrayFill = 120,
    ArrayCopy = 121,
    ArrayInitElem = 122,
    ArrayInitData = 123,
    StructNew = 124,
    StructNewDefault = 125,
    StructGet = 126,
    StructSet = 127,
    RefTestOrCast = 128,
    BrOnCast = 129,
    ConvertExternAny = 130,
};

// FIXME: Batched event replay exists because Swift C++ interop cannot directly instantiate
// FunctionParser<Context> template methods or import WTF::Ref / Wasm::RTT / Wasm::ModuleInformation.
// Fixed 32-byte POD event record batched in a stack-local Swift InlineArray<64, WasmParsedEvent>.
// For opcode events, imm2 packs (uint64_t(startOffset) << 32) | uint32_t(endOffset).
struct WasmParsedEvent {
    uint16_t kind;
    uint16_t flags;
    uint32_t imm0;
    uint64_t imm1;
    uint64_t imm2;
    uint64_t imm3;
};

static_assert(sizeof(WasmParsedEvent) == 32);
static_assert(alignof(WasmParsedEvent) == 8);
static_assert(std::is_trivially_copyable_v<WasmParsedEvent>);

// FIXME: Remove IPInt metadata transfer structs when FunctionIPIntMetadataGenerator moves to Swift.
// Offset into the IPInt metadata byte stream where a 64-bit const RTT* pointer must be patched at commit.
struct WasmIPIntRTTFixup {
    uint32_t metadataOffset;
    uint32_t rttHandle;
};

static_assert(sizeof(WasmIPIntRTTFixup) == 8);
static_assert(std::is_trivially_copyable_v<WasmIPIntRTTFixup>);

// Single loop OSR entry record transferred from Swift to FunctionIPIntMetadataGenerator::m_tierUpCounter.
struct WasmIPIntOSREntry {
    uint32_t pcKey;
    uint32_t loopIndex;
    uint32_t numberOfStackValues;
    uint32_t tryDepth;
};

static_assert(sizeof(WasmIPIntOSREntry) == 16);
static_assert(std::is_trivially_copyable_v<WasmIPIntOSREntry>);

// Exception handler record transferred from Swift to FunctionIPIntMetadataGenerator::m_exceptionHandlers.
struct WasmIPIntExceptionHandler {
    uint8_t type;
    uint8_t pad[3];
    uint32_t start;
    uint32_t end;
    uint32_t target;
    uint32_t targetMetadata;
    uint32_t tryDepth;
    uint32_t exceptionIndexOrDelegateTarget;
};

static_assert(sizeof(WasmIPIntExceptionHandler) == 28);
static_assert(std::is_trivially_copyable_v<WasmIPIntExceptionHandler>);

// Scalar summary header committed once at the end of IPInt metadata generation.
struct WasmIPIntMetadataHeader {
    uint32_t bytecodeSize;
    uint32_t bytecodeOffset;
    uint32_t maxFrameSizeInV128;
    uint32_t maxCalleeStackSize;
    uint32_t numLocals;
    uint32_t numAlignedRethrowSlots;
    uint8_t usesSIMD;
    uint8_t reserved[3];
    uint32_t hotLocals[6];
};

static_assert(sizeof(WasmIPIntMetadataHeader) == 52);
static_assert(std::is_trivially_copyable_v<WasmIPIntMetadataHeader>);

// FIXME: Empty-base facade exists because Swift C++ interop cannot directly access
// Wasm::ModuleInformation, Wasm::RTT, or FunctionParser<Context> template callbacks.
// Empty-base noncopyable, non-Sendable stack facade passed inout to Swift during function-body parsing.
// Zero data members and a non-trivial out-of-line destructor guarantee Swift passes it by address
// and cannot copy, move, store, or share it across threads. All members are non-const so Swift
// requires exclusive inout access for every call.
class SWIFT_NONSENDABLE WasmFunctionSinkFacade {
public:
    WasmFunctionSinkFacade(const WasmFunctionSinkFacade&) = delete;
    WasmFunctionSinkFacade& operator=(const WasmFunctionSinkFacade&) = delete;
    WasmFunctionSinkFacade& operator=(WasmFunctionSinkFacade&&) = delete;
    [[noreturn]] WasmFunctionSinkFacade(WasmFunctionSinkFacade&&) { RELEASE_ASSERT_NOT_REACHED(); }
    ~WasmFunctionSinkFacade();

    // Batch flush and side-table payload transfer (callers guard non-empty spans before crossing).
    void appendAuxU32(std::span<const uint32_t> values NOESCAPE);
    void clearAux();
    SWIFT_UNSAFE bool flushEvents(std::span<const WasmParsedEvent> events NOESCAPE);
    void setSwiftError(std::span<const uint8_t> utf8Message NOESCAPE);

    // Module type-section / RTT / signature queries (UINT32_MAX selects active function signature in rttSlotType).
    WasmFunctionRTTSummary rttSummary(uint32_t typeSignatureIndex);
    WasmTypeInfo rttSlotType(uint32_t typeSignatureIndex, uint32_t slotIndex, bool isReturn);
    WasmFieldInfo rttFieldInfo(uint32_t typeSignatureIndex, uint32_t fieldIndex);

    // Module index-space queries (kind: 0=fnTypeSig, 1=fnIsDeclared, 2=exnTypeSig, 3=memoryIs64).
    uint32_t indexSpaceQuery(uint8_t kind, uint32_t index);
    WasmTableInfo tableInfo(uint32_t tableIndex);
    WasmGlobalInfo globalInfo(uint32_t globalIndex);
    WasmTypeInfo elementType(uint32_t elementIndex);

    // Subtyping and module-level side effects.
    bool isSubtype(WasmTypeInfo sub, WasmTypeInfo sup);
    void markUsesExceptions(bool isModern);
    void incrementOpcodeCount(uint8_t prefix, uint32_t opcode);
    void breakpointTrapIfValidateCrashEnabled();

    // Cold error-path formatting (kind: 0=type, 1=blockSig, 2=opType).
    size_t formatError(uint8_t kind, uint32_t argA, uint64_t argB);
    uint8_t formatBufferByte(size_t index);

    // IPInt single-shot metadata / debug-info commit.
    SWIFT_UNSAFE void commitIPIntMetadata(WasmIPIntMetadataHeader, std::span<const uint8_t> metadata NOESCAPE, std::span<const uint8_t> localInitBytecode NOESCAPE, std::span<const uint32_t> callTargets NOESCAPE, std::span<const WasmIPIntRTTFixup> rttFixups NOESCAPE, std::span<const WasmIPIntOSREntry> osrEntries NOESCAPE, std::span<const WasmIPIntExceptionHandler> handlers NOESCAPE);
    void commitDebugInfo(std::span<const uint32_t> instructionStarts NOESCAPE, std::span<const uint64_t> nextInstructionPairs NOESCAPE, std::span<const WasmTypeInfo> localTypes NOESCAPE);

protected:
    WasmFunctionSinkFacade() = default;
};

static_assert(std::is_empty_v<WasmFunctionSinkFacade>);
static_assert(!std::is_polymorphic_v<WasmFunctionSinkFacade>);
static_assert(!std::is_default_constructible_v<WasmFunctionSinkFacade>);
static_assert(!std::is_copy_constructible_v<WasmFunctionSinkFacade>);
static_assert(!std::is_copy_assignable_v<WasmFunctionSinkFacade>);
static_assert(!std::is_move_assignable_v<WasmFunctionSinkFacade>);
static_assert(std::is_move_constructible_v<WasmFunctionSinkFacade>);
static_assert(!std::is_trivially_destructible_v<WasmFunctionSinkFacade>);

// Out-of-line C++ entry wrapper calling JSCSwift so template headers do not need to include
// JSCSwift-Swift.h directly.
bool parseWasmFunctionBodyWithSwift(WasmFunctionByteSpan, const WasmFunctionContextInfo&, WasmFunctionSinkFacade&);

} // namespace JSC::Wasm

#endif // ENABLE(WEBASSEMBLY)
