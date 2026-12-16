/*
 * Copyright (C) 2026 Apple Inc. All rights reserved.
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
 * THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS''
 * AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
 * THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
 * BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
 * CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
 * SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
 * INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
 * CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
 * THE POSSIBILITY OF SUCH DAMAGE.
 */

// The C++ declarations that the WebAssembly parser Swift in libJavaScriptCore imports (JSCSwiftBoundary.modulemap).
// Heavy internal Wasm headers (WasmModuleInformation.h, WasmNameSection.h, WasmStreamingParser.h, WasmSections.h,
// WasmFormat.h, WasmOps.h, WasmBranchHints.h, WasmTypeDefinition.h, Options.h) are intentionally excluded so
// ThreadSafeRefCounted C++ types and debug-ASSERT-only methods are never exposed to Swift.

#pragma once

#include <wtf/Platform.h>

#if ENABLE(WEBASSEMBLY)

#include "WasmFunctionBoundary.h"
#include <cstddef>
#include <cstdint>
#include <optional>
#include <span>
#include <string>
#include <type_traits>
#include <wtf/Assertions.h>
#include <wtf/SwiftBridging.h>
#include <wtf/text/WTFString.h>

namespace JSC::Wasm {

// Names for instantiations that Swift cannot spell directly.
// FIXME: (rdar://186723514) Receive bytes as a Span once Swift can take a std::span safely.
using WasmByteSpan = std::span<const uint8_t>;
using WasmOptionalUInt32 = std::optional<uint32_t>;

// FIXME: Import WasmSections.h, WasmTypeDefinition.h, and WasmModuleInformation.h directly once WTF::Ref and ThreadSafeRefCounted headers import cleanly into Swift.
enum class WasmSection : uint8_t {
    Begin = 0,
    Type = 1,
    Import = 2,
    Function = 3,
    Table = 4,
    Memory = 5,
    Global = 6,
    Export = 7,
    Start = 8,
    Element = 9,
    Code = 10,
    Data = 11,
    DataCount = 12,
    Exception = 13,
    Custom = 14,
};

enum class WasmStreamingState : uint8_t {
    ModuleHeader,
    SectionID,
    SectionSize,
    SectionPayload,
    CodeSectionSize,
    FunctionSize,
    FunctionPayload,
    Finished,
    FatalError,
};

enum class WasmBranchHint : uint8_t {
    Unlikely = 0,
    Likely = 1,
};

struct WasmBranchHintEntry {
    uint32_t branchOffset;
    WasmBranchHint hint;
};

struct WasmBranchHintFunctionEntry {
    uint32_t functionIndex;
    uint32_t start;
    uint32_t count;
};

struct WasmFunctionNameEntry {
    uint32_t index;
    uint32_t offset;
    uint32_t length;
};

enum class WasmExternalKind : uint8_t {
    Function = 0,
    Table = 1,
    Memory = 2,
    Global = 3,
    Exception = 4,
};

enum class WasmTableInitType : uint8_t {
    Default = 0,
    FromGlobalImport = 1,
    FromRefFunc = 2,
    FromRefNull = 3,
    FromExtendedExpression = 4,
};

enum class WasmGlobalInitType : uint8_t {
    FromGlobalImport = 1,
    FromRefFunc = 2,
    FromExpression = 3,
    FromExtendedExpression = 5,
};

enum class WasmElementKind : uint8_t {
    Active = 0,
    Passive = 1,
    Declared = 2,
};

enum class WasmElementInitType : uint8_t {
    FromGlobal = 0,
    FromRefFunc = 1,
    FromRefNull = 2,
    FromExtendedExpression = 3,
};

enum class WasmRTTKind : uint8_t {
    Function = 0,
    Array = 1,
    Struct = 2,
};

enum class WasmReserveKind : uint8_t {
    RTTs = 0,
    GrowRTTs = 1,
    Globals = 2,
    GrowGlobals = 3,
    Imports = 4,
    ImportFunctionSignatures = 5,
    ImportExceptionSignatures = 6,
    InternalFunctionSignatures = 7,
    Functions = 8,
    Exports = 9,
    Elements = 10,
    DataSegments = 11,
    InternalExceptionSignatures = 12,
    CustomSections = 13,
};

enum class WasmParsedTypeRefKind : uint8_t {
    Scalar = 0,
    AbstractRef = 1,
    ExternalRef = 2,
    IntraGroupRef = 3,
};

struct WasmParsedValueType {
    WasmParsedTypeRefKind refKind;
    int8_t typeKind;
    bool isNullable;
    uint32_t index;
};

struct WasmParsedFieldType {
    WasmParsedValueType valueType;
    int8_t packedType;
    bool isPacked;
    uint8_t mutability;
};

enum class WasmSupertypeKind : uint8_t {
    None = 0,
    External = 1,
    IntraGroup = 2,
};

enum class WasmSubtypeCheckResult : uint8_t {
    Ok = 0,
    ExceededDepth = 1,
    FinalSupertype = 2,
    NotStructuralSubtype = 3,
};

// Opaque value mirror of JSC::Wasm::Type ({ TypeKind, TypeIndex }).
struct WasmType {
    int8_t kind;
    uint64_t index;
};

struct WasmInitExpr {
    uint8_t opcode;
    bool isExtended;
    uint64_t bits;
};

struct WasmTypeDesc {
    int8_t kind;
    int8_t abstractHeapKind;
    uint8_t isAbstract;
    uint8_t isProjection;
    uint8_t concreteRTTKind; // WasmRTTKind raw value if concrete RTT, else 0xFF
    uint64_t index;
};

struct WasmRTTHeader {
    WasmRTTKind kind;
    bool isFinal;
    uint8_t flags; // bit 0: includesI64, bit 1: includesV128, bit 2: includesExnref
    uint32_t displayDepth;
    uint32_t countA; // argumentCount (Function), fieldCount (Struct), 1 (Array)
    uint32_t countB; // returnCount (Function), 0 otherwise
    uint32_t cachedHash;
    bool hasSupertype;
    bool superIsIntraGroup;
    uint64_t superRef; // projection index if superIsIntraGroup, else canonical RTT* address
};

struct WasmEncodedField {
    int8_t kind;
    int8_t abstractOrPackedKind;
    uint8_t concreteRTTKind; // WasmRTTKind raw value if concrete RTT, else 0xFF
    uint8_t flags; // bit 0: isAbstract, bit 1: isProjection, bit 2: isPacked, bit 3: mutability, bit 4: isIntraGroup
    uint64_t indexOrRef; // intra-group projection index when isIntraGroup, else TypeIndex
};

struct WasmEncodedFieldBatch {
    WasmEncodedField f0;
    WasmEncodedField f1;
    WasmEncodedField f2;
    WasmEncodedField f3;
    WasmEncodedField f4;
    WasmEncodedField f5;
    WasmEncodedField f6;
    WasmEncodedField f7;
    uint32_t count;
};

struct WasmStructFieldLayout {
    uint32_t currentOffset;
    uint32_t gapPosition;
    uint32_t gapSize;
};

// FIXME: Remove WasmRecGroupView once RTT and RTTGroup import directly into Swift.
class SWIFT_NONCOPYABLE SWIFT_NONSENDABLE WasmRecGroupView {
public:
    WasmRecGroupView(const WasmRecGroupView&) = delete;
    WasmRecGroupView& operator=(const WasmRecGroupView&) = delete;
    WasmRecGroupView& operator=(WasmRecGroupView&&) = delete;
    [[noreturn]] WasmRecGroupView(WasmRecGroupView&&) { RELEASE_ASSERT_NOT_REACHED(); }
    ~WasmRecGroupView() { }

    uint32_t groupSize() const;
    WasmRTTHeader rttHeader(uint32_t memberIndex) const;
    WasmEncodedFieldBatch rttSlotBatch(uint32_t memberIndex, uint32_t startSlot, bool encodeIntraGroup) const;
    void setRTTHash(uint32_t memberIndex, uint32_t hash) const;
    bool isConcreteSubRTT(uint64_t subIndex, uint64_t parentIndex) const;

protected:
    WasmRecGroupView() = default;
};

// Runtime options & non-constant platform limits passed from C++ to Swift.
struct WasmParserConfig {
    uint32_t inliningSmallFunctionThreshold;
    uint16_t optionFlags;
    uint64_t maxDeclarablePages32;
    uint64_t maxDeclarablePages64;
    uint64_t encodedJSNull;
};

struct WasmModuleCounts {
    uint32_t typeCount;
    uint32_t functionCount;
    size_t functionIndexSpaceSize;
    uint32_t tableCount;
    uint32_t memoryCount;
    uint32_t globalCount;
    uint32_t firstInternalGlobal;
    size_t dataCount;
    bool hasNumberOfDataSegments;
    uint32_t numberOfDataSegments;
    size_t exceptionIndexSpaceSize;
    uint32_t customSectionCount;
};

struct WasmTypeQueryInfo {
    WasmRTTKind kind;
    bool returnsVoid;
    uint32_t count; // argumentCount for Function, fieldCount for Struct, 0 for Array
    uint64_t typeIndex;
};

enum class WasmSlotQueryKind : uint8_t {
    StructField = 0,
    ArrayElement = 1,
    Global = 2,
    Table = 3,
    Memory = 4,
};

struct WasmSlotQueryInfo {
    WasmType type;
    bool flag; // isDefaultable (StructField/ArrayElement), isImmutable (Global), is64Bit (Table/Memory)
};

enum class WasmMutateU32Kind : uint8_t {
    AppendImportFunctionSignature = 0,
    AppendImportExceptionSignature = 1,
    AppendInternalExceptionSignature = 3,
    SetFirstInternalGlobal = 4,
    SetStartFunctionIndexSpace = 5,
    SetNumberOfDataSegments = 6,
    AddDeclaredFunction = 7,
    AddDeclaredException = 8,
    MarkGlobalPortableIfMutable = 9,
    SetCodeSectionSize = 10,
    IncrementSmallFunctionCount = 11,
    SetTotalFunctionSize = 12,
    SetHasGCObjectTypes = 13,
};

// MARK: - Free Boundary Helpers

WasmParserConfig wasmParserConfig();
void wasmCrashIfFailedValidateEnabled();
void wasmLogWarning(std::span<const uint8_t> prefixUTF8 NOESCAPE, std::span<const uint8_t> messageUTF8 NOESCAPE);

// Constructs a fresh isolated WTF::String from UTF-8 bytes (empty span returns emptyString()).
String wasmMakeString(std::span<const uint8_t> utf8Bytes NOESCAPE);

// Type and formatting queries (value-only, no ModuleInformation mutation).
bool wasmIsSubtype(WasmType sub, WasmType parent);
WasmType wasmAbstractRefType(int8_t heapTypeKind, bool isNullable);
// Negative return = abstract TypeKind raw value; non-negative (0..2) = concrete WasmRTTKind raw value.
int8_t wasmTypeIndexKindOrRTT(uint64_t typeIndex);
std::string wasmTypeToString(WasmType);

// MARK: - Streaming Parser Empty-Base Stack Facade

// FIXME: Remove WasmStreamingClientFacade once ModuleInformation and StreamingParserClient import directly into Swift.
// Empty-base stack facade passed inout during StreamingParser::addBytes/finalize; WasmStreamingClientState
// enforces lifecycle, section-order, and bounds invariants with RELEASE_ASSERT before every mutation.
class SWIFT_NONCOPYABLE SWIFT_NONSENDABLE WasmStreamingClientFacade {
public:
    WasmStreamingClientFacade(const WasmStreamingClientFacade&) = delete;
    WasmStreamingClientFacade& operator=(const WasmStreamingClientFacade&) = delete;
    WasmStreamingClientFacade& operator=(WasmStreamingClientFacade&&) = delete;
    [[noreturn]] WasmStreamingClientFacade(WasmStreamingClientFacade&&) { RELEASE_ASSERT_NOT_REACHED(); }
    ~WasmStreamingClientFacade() { }

    // Streaming lifecycle & hashing
    void beginSection(WasmSection);
    void markFailed();
    bool didReceiveSectionData(WasmSection);
    bool didReceiveFunctionData(uint32_t functionIndex, size_t start, size_t end, std::span<const uint8_t> bytes NOESCAPE);
    void didFinishParsing();
    void addHashBytes(std::span<const uint8_t> bytes NOESCAPE);

    // ModuleInformation queries
    WasmModuleCounts moduleCounts();
    WasmTypeQueryInfo queryType(uint32_t index, bool isFunctionSpace);
    WasmSlotQueryInfo querySlot(WasmSlotQueryKind, uint32_t index, uint32_t subIndex);

    // Capacity reservations
    bool reserveCapacity(WasmReserveKind, uint32_t count);

    // Type section & RTT canonicalization
    void beginRecGroup(uint32_t capacity);
    bool appendCandidateFunctionRTT(WasmSupertypeKind, uint32_t superIndex, bool isFinal, std::span<const WasmParsedValueType> args NOESCAPE, std::span<const WasmParsedValueType> rets NOESCAPE);
    bool appendCandidateStructRTT(WasmSupertypeKind, uint32_t superIndex, bool isFinal, std::span<const WasmParsedFieldType> fields NOESCAPE);
    bool appendCandidateArrayRTT(WasmSupertypeKind, uint32_t superIndex, bool isFinal, WasmParsedFieldType element);
    WasmSubtypeCheckResult canonicalizeSingleton(bool isSubtype, bool hasSupertype, bool checkMaxDepth);
    void canonicalizeRecGroup();
    WasmSubtypeCheckResult validateRecGroupSubtype(uint32_t index, bool hasSupertype);

    // Known section mutators
    uint32_t mutateU32(WasmMutateU32Kind, uint32_t value);
    uint32_t appendInternalFunctions(std::span<const uint32_t> typeIndices NOESCAPE);
    uint32_t appendGlobal(WasmType, bool isMutable, bool isImport, WasmGlobalInitType, bool isVector, uint64_t bitsOrLow, uint64_t vectorHigh);
    void appendImport(std::span<const uint8_t> moduleBytes NOESCAPE, std::span<const uint8_t> fieldBytes NOESCAPE, WasmExternalKind, uint32_t kindIndex);
    void appendTable(uint64_t initial, bool hasMaximum, uint64_t maximumOrZero, bool isImport, WasmType, WasmTableInitType, uint64_t initialBitsOrImportNumber, bool isTable64);
    void appendMemory(uint64_t initial, bool hasMaximum, uint64_t maximumOrZero, bool isShared, bool isImport, bool isMemory64);
    void appendExport(std::span<const uint8_t> fieldBytes NOESCAPE, WasmExternalKind, uint32_t kindIndex);
    bool appendElement(WasmElementKind, WasmType elementType, uint32_t tableIndex, WasmInitExpr, std::span<const WasmElementInitType> initTypes NOESCAPE, std::span<const uint64_t> bitsOrIndices NOESCAPE);
    uint64_t appendConstantExpression(std::span<const uint8_t> bytes NOESCAPE, size_t sourceOffset, uint32_t maxStackHeight);
    bool appendDataSegment(bool isActive, WasmInitExpr, uint32_t memoryIndex, std::span<const uint8_t> bytes NOESCAPE);
    bool appendCustomSection(std::span<const uint8_t> nameBytes NOESCAPE, std::span<const uint8_t> payloadBytes NOESCAPE);

    // Custom sub-section mutators (kind: 0=prepareNameSection, 1=setModuleName, 2=commitNameSection, 3=setSourceMappingURL).
    bool setCustomNameBytes(uint8_t kind, std::span<const uint8_t> bytes NOESCAPE);
    uint32_t setNameSectionFunctionNames(std::span<const uint8_t> source NOESCAPE, std::span<const WasmFunctionNameEntry> entries NOESCAPE);
    void addBranchHintsBatch(std::span<const WasmBranchHintFunctionEntry> functions NOESCAPE, std::span<const WasmBranchHintEntry> entries NOESCAPE);

protected:
    WasmStreamingClientFacade() = default;
};

static_assert(std::is_empty_v<WasmStreamingClientFacade>);
static_assert(!std::is_polymorphic_v<WasmStreamingClientFacade>);
static_assert(!std::is_default_constructible_v<WasmStreamingClientFacade>);
static_assert(!std::is_copy_constructible_v<WasmStreamingClientFacade>);
static_assert(!std::is_copy_assignable_v<WasmStreamingClientFacade>);
static_assert(!std::is_move_assignable_v<WasmStreamingClientFacade>);
static_assert(std::is_move_constructible_v<WasmStreamingClientFacade>);
static_assert(!std::is_trivially_destructible_v<WasmStreamingClientFacade>);

} // namespace JSC::Wasm

#endif // ENABLE(WEBASSEMBLY)
