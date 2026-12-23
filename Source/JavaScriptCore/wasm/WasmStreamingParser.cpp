/*
 * Copyright (C) 2018 Yusuke Suzuki <yusukesuzuki@slowstart.org>.
 * Copyright (C) 2023-2026 Apple Inc. All rights reserved.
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
 * PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
 * CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
 * EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
 * PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
 * PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
 * OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
 * OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

#include "config.h"
#include "WasmStreamingParser.h"

#if ENABLE(WEBASSEMBLY)

#include "BytecodeGeneratorContext.h"
#include "JSBigIntSwiftDigits.h"
#include "JSCJSValueInlines.h"
#include "Options.h"
#include "ParserSwiftTypes.h"
#include "TemporalSwiftBoundary.h"
#include "WasmBranchHints.h"
#include "WasmLimits.h"
#include "WasmMemoryInformation.h"
#include "WasmModuleInformation.h"
#include "WasmNameSection.h"
#include "WasmSwiftBoundary.h"
#include "WasmTypeDefinitionInlines.h"
#include "YarrErrorCode.h"
#include "YarrInterpreterSwiftTypes.h"
#include <wtf/DataLog.h>
#include <wtf/FileHandle.h>
#include <wtf/FileSystem.h>
#include <wtf/FixedBitVector.h>
#include <wtf/StdLibExtras.h>
#include <wtf/TZoneMallocInlines.h>
#include <wtf/text/MakeString.h>
#include <wtf/text/StringView.h>

#include "JSCSwift-Swift.h" // NOLINT(build/include_order)

namespace JSC { namespace Wasm {

// Keep WasmSwiftBoundary.h's standalone enums and Swift-side constants in sync with C++.
static_assert(static_cast<uint8_t>(WasmSection::Begin) == static_cast<uint8_t>(Section::Begin)
    && static_cast<uint8_t>(WasmSection::Custom) == static_cast<uint8_t>(Section::Custom)
    && static_cast<uint8_t>(WasmStreamingState::ModuleHeader) == static_cast<uint8_t>(StreamingParser::State::ModuleHeader)
    && static_cast<uint8_t>(WasmStreamingState::FatalError) == static_cast<uint8_t>(StreamingParser::State::FatalError)
    && static_cast<uint8_t>(WasmBranchHint::Unlikely) == static_cast<uint8_t>(BranchHint::Unlikely)
    && static_cast<uint8_t>(WasmBranchHint::Likely) == static_cast<uint8_t>(BranchHint::Likely)
    && static_cast<uint8_t>(WasmExternalKind::Function) == static_cast<uint8_t>(ExternalKind::Function)
    && static_cast<uint8_t>(WasmExternalKind::Exception) == static_cast<uint8_t>(ExternalKind::Exception)
    && static_cast<uint8_t>(WasmRTTKind::Function) == static_cast<uint8_t>(RTTKind::Function)
    && static_cast<uint8_t>(WasmRTTKind::Struct) == static_cast<uint8_t>(RTTKind::Struct)
    && static_cast<uint8_t>(WasmTableInitType::Default) == static_cast<uint8_t>(TableInformation::Default)
    && static_cast<uint8_t>(WasmTableInitType::FromExtendedExpression) == static_cast<uint8_t>(TableInformation::FromExtendedExpression)
    && static_cast<uint8_t>(WasmGlobalInitType::FromGlobalImport) == static_cast<uint8_t>(GlobalInformation::FromGlobalImport)
    && static_cast<uint8_t>(WasmGlobalInitType::FromExtendedExpression) == static_cast<uint8_t>(GlobalInformation::FromExtendedExpression)
    && static_cast<uint8_t>(WasmElementKind::Active) == static_cast<uint8_t>(Element::Kind::Active)
    && static_cast<uint8_t>(WasmElementKind::Declared) == static_cast<uint8_t>(Element::Kind::Declared)
    && static_cast<uint8_t>(WasmElementInitType::FromGlobal) == static_cast<uint8_t>(Element::InitializationType::FromGlobal)
    && static_cast<uint8_t>(WasmElementInitType::FromExtendedExpression) == static_cast<uint8_t>(Element::InitializationType::FromExtendedExpression));

static_assert(static_cast<int8_t>(TypeKind::I32) == -1
    && static_cast<int8_t>(TypeKind::I64) == -2
    && static_cast<int8_t>(TypeKind::F32) == -3
    && static_cast<int8_t>(TypeKind::F64) == -4
    && static_cast<int8_t>(TypeKind::V128) == -5
    && static_cast<int8_t>(TypeKind::Noexnref) == -12
    && static_cast<int8_t>(TypeKind::Nofuncref) == -13
    && static_cast<int8_t>(TypeKind::Noexternref) == -14
    && static_cast<int8_t>(TypeKind::Noneref) == -15
    && static_cast<int8_t>(TypeKind::Funcref) == -16
    && static_cast<int8_t>(TypeKind::Externref) == -17
    && static_cast<int8_t>(TypeKind::Anyref) == -18
    && static_cast<int8_t>(TypeKind::Eqref) == -19
    && static_cast<int8_t>(TypeKind::I31ref) == -20
    && static_cast<int8_t>(TypeKind::Structref) == -21
    && static_cast<int8_t>(TypeKind::Arrayref) == -22
    && static_cast<int8_t>(TypeKind::Exnref) == -23
    && static_cast<int8_t>(TypeKind::Ref) == -28
    && static_cast<int8_t>(TypeKind::RefNull) == -29
    && static_cast<int8_t>(TypeKind::Void) == -64);

static_assert(static_cast<int8_t>(PackedType::I8) == -8
    && static_cast<int8_t>(PackedType::I16) == -9);

static_assert(maxModuleSize == 1024 * 1024 * 1024
    && maxFunctionSize == 7654321
    && maxTypes == 1000000
    && maxFunctionParams == 1000
    && maxFunctionReturns == 1000
    && maxStructFieldCount == 10000
    && maxRecursionGroupCount == 1000000
    && maxNumberOfRecursionGroups == 1000000
    && maxSubtypeSupertypeCount == 1
    && maxSubtypeDepth == 63
    && maxImports == 1000000
    && maxFunctions == 1000000
    && maxTables == 100000
    && maxMemories == 100
    && maxGlobals == 1000000
    && maxExports == 1000000
    && maxTableEntries == 10000000
    && maxDataSegments == 100000
    && maxExceptions == 1000000
    && maxArrayNewFixedArgs == 10000);

static inline Section toCxxSection(WasmSection section)
{
    RELEASE_ASSERT(static_cast<uint8_t>(section) <= static_cast<uint8_t>(WasmSection::Custom));
    return static_cast<Section>(static_cast<uint8_t>(section));
}

static inline StreamingParser::State toCxxStreamingState(WasmStreamingState state)
{
    RELEASE_ASSERT(static_cast<uint8_t>(state) <= static_cast<uint8_t>(WasmStreamingState::FatalError));
    return static_cast<StreamingParser::State>(static_cast<uint8_t>(state));
}

static inline ExternalKind toCxxExternalKind(WasmExternalKind kind)
{
    RELEASE_ASSERT(static_cast<uint8_t>(kind) <= static_cast<uint8_t>(WasmExternalKind::Exception));
    return static_cast<ExternalKind>(static_cast<uint8_t>(kind));
}

static inline Type toCxxType(WasmType t)
{
    RELEASE_ASSERT(isValidTypeKind(t.kind));
    return Type { static_cast<TypeKind>(t.kind), static_cast<TypeIndex>(t.index) };
}

static inline WasmType fromCxxType(Type t)
{
    return WasmType { static_cast<int8_t>(t.kind()), static_cast<uint64_t>(t.index()) };
}

static inline WasmRTTKind fromCxxRTTKind(RTTKind kind)
{
    return static_cast<WasmRTTKind>(static_cast<uint8_t>(kind));
}

static inline I32InitExpr toCxxInitExpr(WasmInitExpr expr)
{
    RELEASE_ASSERT(expr.opcode == I32Const || expr.opcode == I64Const || expr.opcode == GetGlobal);
    if (expr.isExtended)
        return I32InitExpr::extendedExpression(expr.bits);
    if (expr.opcode == GetGlobal)
        return I32InitExpr::globalImport(expr.bits);
    return I32InitExpr::constValue(expr.bits);
}

static bool copyBytesToName(std::span<const uint8_t> bytes, Name& outName)
{
    Name name;
    if (!bytes.empty()) {
        if (!name.tryReserveInitialCapacity(bytes.size()))
            return false;
        name.append(spanReinterpretCast<const char8_t>(bytes));
    }
    outName = WTF::move(name);
    return true;
}

// MARK: - Free Boundary Helpers

WasmParserConfig wasmParserConfig()
{
    uint16_t optionFlags = 0;
    if (Options::useEagerWasmModuleHashing())
        optionFlags |= 1u << 0;
    if (Options::dumpWasmWarnings())
        optionFlags |= 1u << 1;
    if (Options::useWasmFaultSignalHandler())
        optionFlags |= 1u << 2;
    if (Options::useWasmMemory64())
        optionFlags |= 1u << 3;
    if (Options::useWasmMultiMemory())
        optionFlags |= 1u << 4;
    if (Options::useWasmSIMD())
        optionFlags |= 1u << 5;
    if (Options::useWasmRelaxedSIMD())
        optionFlags |= 1u << 6;
#if ENABLE(B3_JIT)
    optionFlags |= 1u << 7;
#endif
    return WasmParserConfig {
        Options::wasmInliningSmallFunctionThreshold(),
        optionFlags,
        maxDeclarablePages(AddressType { false }),
        maxDeclarablePages(AddressType { true }),
        static_cast<uint64_t>(JSValue::encode(jsNull())),
    };
}

void wasmCrashIfFailedValidateEnabled()
{
    if (ASSERT_ENABLED && Options::crashOnFailedWasmValidate()) [[unlikely]]
        CRASH();
}

void wasmLogWarning(std::span<const uint8_t> prefixUTF8 NOESCAPE, std::span<const uint8_t> messageUTF8 NOESCAPE)
{
    dataLogLn(String::fromUTF8(prefixUTF8), String::fromUTF8(messageUTF8));
}

String wasmMakeString(std::span<const uint8_t> utf8Bytes NOESCAPE)
{
    return utf8Bytes.empty() ? emptyString() : String::fromUTF8(utf8Bytes);
}

bool wasmIsSubtype(WasmType sub, WasmType parent)
{
    return isSubtype(toCxxType(sub), toCxxType(parent));
}

WasmType wasmAbstractRefType(int8_t heapTypeKind, bool isNullable)
{
    RELEASE_ASSERT(isValidHeapTypeKind(heapTypeKind));
    return fromCxxType(Type { isNullable ? TypeKind::RefNull : TypeKind::Ref, typeIndexFromTypeKind(static_cast<TypeKind>(heapTypeKind)) });
}

int8_t wasmTypeIndexKindOrRTT(uint64_t typeIndex)
{
    auto idx = static_cast<TypeIndex>(typeIndex);
    if (isAbstractTypeIndex(idx))
        return static_cast<int8_t>(typeIndexAsTypeKind(idx));
    if (RefPtr rtt = TypeInformation::tryGetRTT(idx))
        return static_cast<int8_t>(rtt->kind());
    return static_cast<int8_t>(WasmRTTKind::Struct);
}

std::string wasmTypeToString(WasmType type)
{
    auto ascii = WTF::toString(toCxxType(type)).ascii();
    return std::string(ascii.data(), ascii.length());
}

// MARK: - WasmStreamingClientState

class WasmStreamingClientState final : public WasmStreamingClientFacade {
    WTF_MAKE_NONCOPYABLE(WasmStreamingClientState);
    WTF_MAKE_NONMOVABLE(WasmStreamingClientState);
    WTF_FORBID_HEAP_ALLOCATION;
public:
    explicit WasmStreamingClientState(StreamingParser& parser)
        : m_parser(parser)
        , m_info(parser.m_info.get())
        , m_client(parser.m_client)
        , m_hasher(parser.m_hasher)
    {
    }

    void assertMutable() const
    {
        RELEASE_ASSERT(!m_parser.m_finished && !m_parser.m_failed);
    }

    const RTT* resolveSupertype(WasmSupertypeKind kind, uint32_t index) const
    {
        switch (kind) {
        case WasmSupertypeKind::None:
            return nullptr;
        case WasmSupertypeKind::External:
            RELEASE_ASSERT(index < m_info.typeCount());
            return &m_info.rtt(TypeSignatureIndex(index));
        case WasmSupertypeKind::IntraGroup:
            RELEASE_ASSERT(index < m_recGroupRTTs.size());
            return m_recGroupRTTs[index].ptr();
        }
        RELEASE_ASSERT_NOT_REACHED();
    }

    Type resolveParsedValueType(const WasmParsedValueType& desc) const
    {
        switch (desc.refKind) {
        case WasmParsedTypeRefKind::Scalar:
            RELEASE_ASSERT(isValidTypeKind(desc.typeKind));
            return Type { static_cast<TypeKind>(desc.typeKind), 0 };
        case WasmParsedTypeRefKind::AbstractRef:
            RELEASE_ASSERT(isValidHeapTypeKind(desc.typeKind));
            return Type { desc.isNullable ? TypeKind::RefNull : TypeKind::Ref, typeIndexFromTypeKind(static_cast<TypeKind>(desc.typeKind)) };
        case WasmParsedTypeRefKind::ExternalRef:
            RELEASE_ASSERT(desc.index < m_info.typeCount());
            return Type { desc.isNullable ? TypeKind::RefNull : TypeKind::Ref, m_info.rtt(TypeSignatureIndex(desc.index)).asTypeIndex() };
        case WasmParsedTypeRefKind::IntraGroupRef:
            return Type { desc.isNullable ? TypeKind::RefNull : TypeKind::Ref, encodeIntraGroupRef(desc.index) };
        }
        RELEASE_ASSERT_NOT_REACHED();
    }

    FieldType resolveParsedFieldType(const WasmParsedFieldType& desc) const
    {
        RELEASE_ASSERT(desc.mutability <= 1);
        Mutability mutability = static_cast<Mutability>(desc.mutability);
        if (desc.isPacked) {
            RELEASE_ASSERT(isValidPackedType(desc.packedType));
            return FieldType { StorageType(static_cast<PackedType>(desc.packedType)), mutability };
        }
        return FieldType { StorageType(resolveParsedValueType(desc.valueType)), mutability };
    }

    static WasmSubtypeCheckResult checkCanonicalSubtype(const RTT& canonical, bool hasSupertype, bool checkMaxDepth)
    {
        if (checkMaxDepth && canonical.displaySizeExcludingThis() > maxSubtypeDepth)
            return WasmSubtypeCheckResult::ExceededDepth;
        if (!hasSupertype)
            return WasmSubtypeCheckResult::Ok;
        RELEASE_ASSERT(canonical.displaySizeExcludingThis() > 0);
        const RTT* superRTT = canonical.displayEntry(canonical.displaySizeExcludingThis() - 1);
        RELEASE_ASSERT(superRTT);
        if (superRTT->isFinalType())
            return WasmSubtypeCheckResult::FinalSupertype;
        if (!canonical.isStructuralSubtypeOf(*superRTT))
            return WasmSubtypeCheckResult::NotStructuralSubtype;
        return WasmSubtypeCheckResult::Ok;
    }

    bool deliverFunctionData(uint32_t functionIndex, size_t start, size_t end, std::span<const uint8_t> bytes)
    {
        assertMutable();
        RELEASE_ASSERT(m_parser.m_codeSectionStarted);
        RELEASE_ASSERT(functionIndex == m_parser.m_nextFunctionIndex && functionIndex < m_info.functions.size());

        auto& function = m_info.functions[functionIndex];
        function.start = start;
        function.end = end;
        function.data = Vector<uint8_t>(bytes);
        ++m_parser.m_nextFunctionIndex;
        if (!m_client.didReceiveFunctionData(FunctionCodeIndex(functionIndex), function)) {
            m_parser.m_failed = true;
            return false;
        }
        return true;
    }

    StreamingParser& m_parser;
    ModuleInformation& m_info;
    StreamingParserClient& m_client;
    SHA1& m_hasher;
    RefPtr<NameSection> m_pendingNameSection;
    Vector<Ref<const RTT>> m_recGroupRTTs;
};

#define CLIENT_STATE() auto& state = static_cast<WasmStreamingClientState&>(*this)

void WasmStreamingClientFacade::beginSection(WasmSection section)
{
    CLIENT_STATE();
    state.assertMutable();
    RELEASE_ASSERT(section != WasmSection::Begin && section != WasmSection::Code);
    Section cxxSection = toCxxSection(section);
    if (section != WasmSection::Custom) {
        RELEASE_ASSERT(validateOrder(state.m_parser.m_previousKnownSection, cxxSection));
        if (section == WasmSection::Data)
            RELEASE_ASSERT(!state.m_parser.m_codeSectionStarted || state.m_parser.m_nextFunctionIndex == state.m_info.functions.size());
        else
            RELEASE_ASSERT(!state.m_parser.m_codeSectionStarted);
        state.m_parser.m_previousKnownSection = cxxSection;
    }
}

void WasmStreamingClientFacade::markFailed()
{
    CLIENT_STATE();
    state.m_parser.m_failed = true;
}

bool WasmStreamingClientFacade::didReceiveSectionData(WasmSection section)
{
    CLIENT_STATE();
    state.assertMutable();
    RELEASE_ASSERT(section != WasmSection::Begin);
    if (!state.m_client.didReceiveSectionData(toCxxSection(section))) {
        state.m_parser.m_failed = true;
        return false;
    }
    return true;
}

bool WasmStreamingClientFacade::didReceiveFunctionData(uint32_t functionIndex, size_t start, size_t end, std::span<const uint8_t> bytes NOESCAPE)
{
    CLIENT_STATE();
    return state.deliverFunctionData(functionIndex, start, end, bytes);
}

void WasmStreamingClientFacade::didFinishParsing()
{
    CLIENT_STATE();
    state.assertMutable();
    RELEASE_ASSERT(state.m_parser.m_nextFunctionIndex == state.m_info.functions.size());

    state.m_parser.m_finished = true;
    if (Options::useEagerWasmModuleHashing()) [[unlikely]]
        state.m_info.nameSection().setHash(state.m_hasher.computeHexDigest());
    state.m_info.importShouldBeHidden = FixedBitVector(state.m_info.imports.size());
    state.m_client.didFinishParsing();
}

void WasmStreamingClientFacade::addHashBytes(std::span<const uint8_t> bytes NOESCAPE)
{
    CLIENT_STATE();
    state.m_hasher.addBytes(bytes);
}

// Queries
WasmModuleCounts WasmStreamingClientFacade::moduleCounts()
{
    CLIENT_STATE();
    const auto& info = state.m_info;
    return WasmModuleCounts {
        info.typeCount(),
        static_cast<uint32_t>(info.functions.size()),
        info.functionIndexSpaceSize(),
        info.tableCount(),
        info.memoryCount(),
        info.globalCount(),
        info.firstInternalGlobal,
        info.data.size(),
        info.numberOfDataSegments.has_value(),
        info.numberOfDataSegments.value_or(0),
        info.exceptionIndexSpaceSize(),
        static_cast<uint32_t>(info.customSections.size()),
    };
}

WasmTypeQueryInfo WasmStreamingClientFacade::queryType(uint32_t index, bool isFunctionSpace)
{
    CLIENT_STATE();
    const auto& info = state.m_info;
    const RTT& rtt = [&] -> const RTT& {
        if (isFunctionSpace) {
            RELEASE_ASSERT(index < info.functionIndexSpaceSize());
            return info.rtt(FunctionSpaceIndex(index));
        }
        RELEASE_ASSERT(index < info.typeCount());
        return info.rtt(TypeSignatureIndex(index));
    }();
    uint32_t count = 0;
    bool returnsVoid = false;
    if (rtt.kind() == RTTKind::Function) {
        count = rtt.argumentCount();
        returnsVoid = rtt.returnsVoid();
    } else if (rtt.kind() == RTTKind::Struct)
        count = rtt.fieldCount();
    return WasmTypeQueryInfo {
        fromCxxRTTKind(rtt.kind()),
        returnsVoid,
        count,
        static_cast<uint64_t>(rtt.asTypeIndex()),
    };
}

WasmSlotQueryInfo WasmStreamingClientFacade::querySlot(WasmSlotQueryKind kind, uint32_t index, uint32_t subIndex)
{
    CLIENT_STATE();
    const auto& info = state.m_info;
    switch (kind) {
    case WasmSlotQueryKind::StructField: {
        RELEASE_ASSERT(index < info.typeCount());
        const RTT& rtt = info.rtt(TypeSignatureIndex(index));
        RELEASE_ASSERT(subIndex < rtt.fieldCount());
        const auto& field = rtt.field(StructFieldCount(subIndex));
        return WasmSlotQueryInfo { fromCxxType(field.type.unpacked()), isDefaultableType(field.type) };
    }
    case WasmSlotQueryKind::ArrayElement: {
        RELEASE_ASSERT(index < info.typeCount());
        const auto& elem = info.rtt(TypeSignatureIndex(index)).elementType();
        return WasmSlotQueryInfo { fromCxxType(elem.type.unpacked()), isDefaultableType(elem.type) };
    }
    case WasmSlotQueryKind::Global: {
        RELEASE_ASSERT(index < info.globals.size());
        const auto& global = info.globals[index];
        return WasmSlotQueryInfo { fromCxxType(global.type), global.mutability == Mutability::Immutable };
    }
    case WasmSlotQueryKind::Table: {
        RELEASE_ASSERT(index < info.tables.size());
        const auto& table = info.tables[index];
        return WasmSlotQueryInfo { fromCxxType(table.wasmType()), table.addressType().is64Bit() };
    }
    case WasmSlotQueryKind::Memory: {
        RELEASE_ASSERT(index < info.memories.size());
        return WasmSlotQueryInfo { WasmType { 0, 0 }, info.memories[index].isMemory64() };
    }
    }
    RELEASE_ASSERT_NOT_REACHED();
}

// Capacity reservations
bool WasmStreamingClientFacade::reserveCapacity(WasmReserveKind kind, uint32_t count)
{
    CLIENT_STATE();
    state.assertMutable();
    auto& info = state.m_info;
    switch (kind) {
    case WasmReserveKind::RTTs:
        RELEASE_ASSERT(!info.m_rtts.capacity());
        return info.m_rtts.tryReserveInitialCapacity(count);
    case WasmReserveKind::GrowRTTs:
        return info.m_rtts.tryGrowCapacityBy(count);
    case WasmReserveKind::Globals:
        RELEASE_ASSERT(!info.globals.capacity());
        return info.globals.tryReserveInitialCapacity(count);
    case WasmReserveKind::GrowGlobals:
        return info.globals.tryGrowCapacityBy(count);
    case WasmReserveKind::Imports:
        RELEASE_ASSERT(!info.imports.capacity());
        return info.imports.tryReserveInitialCapacity(count);
    case WasmReserveKind::ImportFunctionSignatures:
        RELEASE_ASSERT(!info.importFunctionTypeSignatureIndices.capacity());
        return info.importFunctionTypeSignatureIndices.tryReserveInitialCapacity(count);
    case WasmReserveKind::ImportExceptionSignatures:
        RELEASE_ASSERT(!info.importExceptionTypeSignatureIndices.capacity());
        return info.importExceptionTypeSignatureIndices.tryReserveInitialCapacity(count);
    case WasmReserveKind::InternalFunctionSignatures:
        RELEASE_ASSERT(!info.internalFunctionTypeSignatureIndices.capacity());
        return info.internalFunctionTypeSignatureIndices.tryReserveInitialCapacity(count);
    case WasmReserveKind::Functions:
        RELEASE_ASSERT(!info.functions.capacity());
        return info.functions.tryReserveInitialCapacity(count);
    case WasmReserveKind::Exports:
        RELEASE_ASSERT(!info.exports.capacity());
        return info.exports.tryReserveInitialCapacity(count);
    case WasmReserveKind::Elements:
        RELEASE_ASSERT(!info.elements.capacity());
        return info.elements.tryReserveInitialCapacity(count);
    case WasmReserveKind::DataSegments:
        RELEASE_ASSERT(!info.data.capacity());
        return info.data.tryReserveInitialCapacity(count);
    case WasmReserveKind::InternalExceptionSignatures:
        RELEASE_ASSERT(!info.internalExceptionTypeSignatureIndices.capacity());
        return info.internalExceptionTypeSignatureIndices.tryReserveInitialCapacity(count);
    case WasmReserveKind::CustomSections:
        return info.customSections.tryReserveCapacity(count);
    }
    RELEASE_ASSERT_NOT_REACHED();
}

// Type section & RTT canonicalization
void WasmStreamingClientFacade::beginRecGroup(uint32_t capacity)
{
    CLIENT_STATE();
    state.assertMutable();
    state.m_recGroupRTTs.clear();
    state.m_recGroupRTTs.reserveInitialCapacity(capacity);
}

bool WasmStreamingClientFacade::appendCandidateFunctionRTT(WasmSupertypeKind superKind, uint32_t superIndex, bool isFinal, std::span<const WasmParsedValueType> args NOESCAPE, std::span<const WasmParsedValueType> rets NOESCAPE)
{
    CLIENT_STATE();
    state.assertMutable();
    Vector<Type, 16> argTypes;
    argTypes.reserveInitialCapacity(args.size());
    for (const auto& desc : args)
        argTypes.append(state.resolveParsedValueType(desc));
    Vector<Type, 16> retTypes;
    retTypes.reserveInitialCapacity(rets.size());
    for (const auto& desc : rets)
        retTypes.append(state.resolveParsedValueType(desc));
    auto rtt = TypeInformation::tryCreateCandidateFunctionRTT(retTypes.span(), argTypes.span(), state.resolveSupertype(superKind, superIndex), isFinal);
    if (!rtt)
        return false;
    state.m_recGroupRTTs.append(rtt.releaseNonNull());
    return true;
}

bool WasmStreamingClientFacade::appendCandidateStructRTT(WasmSupertypeKind superKind, uint32_t superIndex, bool isFinal, std::span<const WasmParsedFieldType> fields NOESCAPE)
{
    CLIENT_STATE();
    state.assertMutable();
    Vector<FieldType, 16> fieldTypes;
    fieldTypes.reserveInitialCapacity(fields.size());
    for (const auto& desc : fields)
        fieldTypes.append(state.resolveParsedFieldType(desc));
    auto rtt = TypeInformation::tryCreateCandidateStructRTT(fieldTypes.span(), state.resolveSupertype(superKind, superIndex), isFinal);
    if (!rtt)
        return false;
    state.m_recGroupRTTs.append(rtt.releaseNonNull());
    return true;
}

bool WasmStreamingClientFacade::appendCandidateArrayRTT(WasmSupertypeKind superKind, uint32_t superIndex, bool isFinal, WasmParsedFieldType element)
{
    CLIENT_STATE();
    state.assertMutable();
    auto rtt = TypeInformation::tryCreateCandidateArrayRTT(state.resolveParsedFieldType(element), state.resolveSupertype(superKind, superIndex), isFinal);
    if (!rtt)
        return false;
    state.m_recGroupRTTs.append(rtt.releaseNonNull());
    return true;
}

WasmSubtypeCheckResult WasmStreamingClientFacade::canonicalizeSingleton(bool isSubtype, bool hasSupertype, bool checkMaxDepth)
{
    CLIENT_STATE();
    state.assertMutable();
    RELEASE_ASSERT(state.m_recGroupRTTs.size() == 1);
    Ref canonical = TypeInformation::canonicalizeSingleton(state.m_recGroupRTTs.takeLast());
    if (isSubtype) {
        auto check = WasmStreamingClientState::checkCanonicalSubtype(canonical.get(), hasSupertype, checkMaxDepth);
        if (check != WasmSubtypeCheckResult::Ok)
            return check;
    }
    state.m_info.m_rtts.append(WTF::move(canonical));
    return WasmSubtypeCheckResult::Ok;
}

void WasmStreamingClientFacade::canonicalizeRecGroup()
{
    CLIENT_STATE();
    state.assertMutable();
    RELEASE_ASSERT(!state.m_recGroupRTTs.isEmpty());
    state.m_recGroupRTTs = TypeInformation::canonicalizeRecursionGroup(WTF::move(state.m_recGroupRTTs));
    for (const auto& rtt : state.m_recGroupRTTs)
        state.m_info.m_rtts.append(rtt.copyRef());
}

WasmSubtypeCheckResult WasmStreamingClientFacade::validateRecGroupSubtype(uint32_t index, bool hasSupertype)
{
    CLIENT_STATE();
    state.assertMutable();
    RELEASE_ASSERT(index < state.m_recGroupRTTs.size());
    return WasmStreamingClientState::checkCanonicalSubtype(state.m_recGroupRTTs[index].get(), hasSupertype, /* checkMaxDepth */ true);
}

// Known section mutators
uint32_t WasmStreamingClientFacade::mutateU32(WasmMutateU32Kind kind, uint32_t value)
{
    CLIENT_STATE();
    state.assertMutable();
    auto& info = state.m_info;
    switch (kind) {
    case WasmMutateU32Kind::AppendImportFunctionSignature: {
        RELEASE_ASSERT(value < info.typeCount());
        uint32_t kindIndex = info.importFunctionTypeSignatureIndices.size();
        info.importFunctionTypeSignatureIndices.append(TypeSignatureIndex(value));
        return kindIndex;
    }
    case WasmMutateU32Kind::AppendImportExceptionSignature: {
        RELEASE_ASSERT(value < info.typeCount());
        uint32_t kindIndex = info.importExceptionTypeSignatureIndices.size();
        info.importExceptionTypeSignatureIndices.append(TypeSignatureIndex(value));
        return kindIndex;
    }
    case WasmMutateU32Kind::AppendInternalExceptionSignature:
        RELEASE_ASSERT(value < info.typeCount());
        info.internalExceptionTypeSignatureIndices.append(TypeSignatureIndex(value));
        return 0;
    case WasmMutateU32Kind::SetFirstInternalGlobal:
        info.firstInternalGlobal = value;
        return 0;
    case WasmMutateU32Kind::SetStartFunctionIndexSpace:
        RELEASE_ASSERT(value < info.functionIndexSpaceSize());
        info.startFunctionIndexSpace = value;
        return 0;
    case WasmMutateU32Kind::SetNumberOfDataSegments:
        info.numberOfDataSegments = value;
        return 0;
    case WasmMutateU32Kind::AddDeclaredFunction:
        RELEASE_ASSERT(value < info.functionIndexSpaceSize());
        info.addDeclaredFunction(FunctionSpaceIndex(value));
        return 0;
    case WasmMutateU32Kind::AddDeclaredException:
        RELEASE_ASSERT(value < info.exceptionIndexSpaceSize());
        info.addDeclaredException(value);
        return 0;
    case WasmMutateU32Kind::MarkGlobalPortableIfMutable:
        RELEASE_ASSERT(value < info.globals.size());
        if (info.globals[value].mutability == Mutability::Mutable)
            info.globals[value].bindingMode = GlobalInformation::BindingMode::Portable;
        return 0;
    case WasmMutateU32Kind::SetCodeSectionSize:
        RELEASE_ASSERT(!state.m_parser.m_codeSectionStarted);
        RELEASE_ASSERT(validateOrder(state.m_parser.m_previousKnownSection, Section::Code));
        state.m_parser.m_previousKnownSection = Section::Code;
        state.m_parser.m_codeSectionStarted = true;
        info.codeSectionSize = value;
        return 0;
    case WasmMutateU32Kind::IncrementSmallFunctionCount:
        RELEASE_ASSERT(state.m_parser.m_codeSectionStarted);
        ++info.m_numSmallFunctions;
        return 0;
    case WasmMutateU32Kind::SetTotalFunctionSize:
        RELEASE_ASSERT(state.m_parser.m_codeSectionStarted);
        info.setTotalFunctionSize(value);
        return 0;
    case WasmMutateU32Kind::SetHasGCObjectTypes:
        info.m_hasGCObjectTypes = true;
        return 0;
    }
    RELEASE_ASSERT_NOT_REACHED();
}

uint32_t WasmStreamingClientFacade::appendInternalFunctions(std::span<const uint32_t> typeIndices NOESCAPE)
{
    CLIENT_STATE();
    state.assertMutable();
    auto& info = state.m_info;
    uint32_t typeCount = info.typeCount();
    for (uint32_t i = 0; i < typeIndices.size(); ++i) {
        uint32_t typeNumber = typeIndices[i];
        RELEASE_ASSERT(typeNumber < typeCount);
        if (info.rtt(TypeSignatureIndex(typeNumber)).kind() != RTTKind::Function)
            return i;
        info.internalFunctionTypeSignatureIndices.append(TypeSignatureIndex(typeNumber));
        info.functions.append({ 0, 0, Vector<uint8_t>() });
    }
    return UINT32_MAX;
}

uint32_t WasmStreamingClientFacade::appendGlobal(WasmType type, bool isMutable, bool isImport, WasmGlobalInitType initType, bool isVector, uint64_t bitsOrLow, uint64_t vectorHigh)
{
    CLIENT_STATE();
    state.assertMutable();
    GlobalInformation global;
    global.type = toCxxType(type);
    global.mutability = isMutable ? Mutability::Mutable : Mutability::Immutable;
    if (isImport) {
        if (isMutable)
            global.bindingMode = GlobalInformation::BindingMode::Portable;
    } else {
        RELEASE_ASSERT(initType == WasmGlobalInitType::FromGlobalImport || initType == WasmGlobalInitType::FromRefFunc || initType == WasmGlobalInitType::FromExpression || initType == WasmGlobalInitType::FromExtendedExpression);
        global.initializationType = static_cast<GlobalInformation::InitializationType>(static_cast<uint8_t>(initType));
        if (isVector) {
            v128_t vector;
            vector.u64x2[0] = bitsOrLow;
            vector.u64x2[1] = vectorHigh;
            global.initialBits.initialVector = vector;
        } else
            global.initialBits.initialBitsOrImportNumber = bitsOrLow;
    }
    uint32_t kindIndex = state.m_info.globals.size();
    state.m_info.globals.append(WTF::move(global));
    return kindIndex;
}

void WasmStreamingClientFacade::appendImport(std::span<const uint8_t> moduleBytes NOESCAPE, std::span<const uint8_t> fieldBytes NOESCAPE, WasmExternalKind kind, uint32_t kindIndex)
{
    CLIENT_STATE();
    state.assertMutable();
    Name moduleName;
    RELEASE_ASSERT(copyBytesToName(moduleBytes, moduleName));
    Name fieldName;
    RELEASE_ASSERT(copyBytesToName(fieldBytes, fieldName));
    state.m_info.imports.append({ WTF::move(moduleName), WTF::move(fieldName), toCxxExternalKind(kind), kindIndex });
}

void WasmStreamingClientFacade::appendTable(uint64_t initial, bool hasMaximum, uint64_t maximumOrZero, bool isImport, WasmType wasmType, WasmTableInitType initType, uint64_t initialBitsOrImportNumber, bool isTable64)
{
    CLIENT_STATE();
    state.assertMutable();
    Type cxxType = toCxxType(wasmType);
    TableElementType elementType = isSubtype(cxxType, funcrefType()) ? TableElementType::Funcref : TableElementType::Externref;
    RELEASE_ASSERT(static_cast<uint8_t>(initType) <= static_cast<uint8_t>(WasmTableInitType::FromExtendedExpression));
    auto cxxInitType = static_cast<TableInformation::InitializationType>(static_cast<uint8_t>(initType));
    std::optional<uint64_t> maximum = hasMaximum ? std::optional<uint64_t>(maximumOrZero) : std::nullopt;
    state.m_info.tables.append(TableInformation(initial, maximum, isImport, elementType, cxxType, cxxInitType, initialBitsOrImportNumber, isTable64));
}

void WasmStreamingClientFacade::appendMemory(uint64_t initial, bool hasMaximum, uint64_t maximumOrZero, bool isShared, bool isImport, bool isMemory64)
{
    CLIENT_STATE();
    state.assertMutable();
    PageCount maximumPageCount = hasMaximum ? PageCount(maximumOrZero) : PageCount();
    state.m_info.memories.append(MemoryInformation(PageCount(initial), maximumPageCount, isShared, isImport, isMemory64));
}

void WasmStreamingClientFacade::appendExport(std::span<const uint8_t> fieldBytes NOESCAPE, WasmExternalKind kind, uint32_t kindIndex)
{
    CLIENT_STATE();
    state.assertMutable();
    Name fieldName;
    RELEASE_ASSERT(copyBytesToName(fieldBytes, fieldName));
    state.m_info.exports.append({ WTF::move(fieldName), toCxxExternalKind(kind), kindIndex });
}

bool WasmStreamingClientFacade::appendElement(WasmElementKind kind, WasmType elementType, uint32_t tableIndex, WasmInitExpr initExpr, std::span<const WasmElementInitType> initTypes NOESCAPE, std::span<const uint64_t> bitsOrIndices NOESCAPE)
{
    CLIENT_STATE();
    state.assertMutable();
    RELEASE_ASSERT(initTypes.size() == bitsOrIndices.size());
    RELEASE_ASSERT(static_cast<uint8_t>(kind) <= static_cast<uint8_t>(WasmElementKind::Declared));
    auto cxxKind = static_cast<Element::Kind>(static_cast<uint8_t>(kind));
    Element element = (cxxKind == Element::Kind::Active)
        ? Element(cxxKind, toCxxType(elementType), tableIndex, toCxxInitExpr(initExpr))
        : Element(cxxKind, toCxxType(elementType));
    if (!element.initTypes.tryReserveInitialCapacity(initTypes.size()))
        return false;
    if (!element.initialBitsOrIndices.tryReserveInitialCapacity(bitsOrIndices.size()))
        return false;
    for (auto t : initTypes) {
        RELEASE_ASSERT(static_cast<uint8_t>(t) <= static_cast<uint8_t>(WasmElementInitType::FromExtendedExpression));
        element.initTypes.append(static_cast<Element::InitializationType>(static_cast<uint8_t>(t)));
    }
    element.initialBitsOrIndices.append(bitsOrIndices);
    state.m_info.elements.append(WTF::move(element));
    return true;
}

uint64_t WasmStreamingClientFacade::appendConstantExpression(std::span<const uint8_t> bytes NOESCAPE, size_t sourceOffset, uint32_t maxStackHeight)
{
    CLIENT_STATE();
    state.assertMutable();
    if (!state.m_info.constantExpressions.tryConstructAndAppend(ModuleInformation::ConstantExpression { Vector<uint8_t>(bytes), sourceOffset, maxStackHeight }))
        return std::numeric_limits<uint64_t>::max();
    return state.m_info.constantExpressions.size() - 1;
}

bool WasmStreamingClientFacade::appendDataSegment(bool isActive, WasmInitExpr initExpr, uint32_t memoryIndex, std::span<const uint8_t> bytes NOESCAPE)
{
    CLIENT_STATE();
    state.assertMutable();
    auto segment = isActive
        ? Segment::tryCreate(toCxxInitExpr(initExpr), bytes.size(), Segment::Kind::Active, memoryIndex)
        : Segment::tryCreate(std::nullopt, bytes.size(), Segment::Kind::Passive);
    if (!segment)
        return false;
    if (!bytes.empty())
        memcpySpan(segment->span(), bytes);
    state.m_info.data.append(WTF::move(segment));
    return true;
}

bool WasmStreamingClientFacade::appendCustomSection(std::span<const uint8_t> nameBytes NOESCAPE, std::span<const uint8_t> payloadBytes NOESCAPE)
{
    CLIENT_STATE();
    state.assertMutable();
    CustomSection section;
    if (!copyBytesToName(nameBytes, section.name))
        return false;
    if (!payloadBytes.empty()) {
        if (!section.payload.tryReserveInitialCapacity(payloadBytes.size()))
            return false;
        section.payload.append(payloadBytes);
    }
    state.m_info.customSections.append(WTF::move(section));
    return true;
}

// Custom sub-section mutators
bool WasmStreamingClientFacade::setCustomNameBytes(uint8_t kind, std::span<const uint8_t> bytes NOESCAPE)
{
    CLIENT_STATE();
    state.assertMutable();
    switch (kind) {
    case 0: {
        size_t functionIndexSpaceSize = state.m_info.functionIndexSpaceSize();
        state.m_pendingNameSection = nullptr;
        auto nameSection = NameSection::create();
        if (!nameSection->functionNames.tryReserveCapacity(functionIndexSpaceSize))
            return false;
        nameSection->functionNames.resize(functionIndexSpaceSize);
        state.m_pendingNameSection = WTF::move(nameSection);
        return true;
    }
    case 1:
        RELEASE_ASSERT(state.m_pendingNameSection);
        return copyBytesToName(bytes, state.m_pendingNameSection->moduleName);
    case 2:
        RELEASE_ASSERT(state.m_pendingNameSection);
        state.m_info.setNameSection(state.m_pendingNameSection.releaseNonNull());
        return true;
    case 3:
        return copyBytesToName(bytes, state.m_info.sourceMappingURL);
    default:
        RELEASE_ASSERT_NOT_REACHED();
    }
}

uint32_t WasmStreamingClientFacade::setNameSectionFunctionNames(std::span<const uint8_t> source NOESCAPE, std::span<const WasmFunctionNameEntry> entries NOESCAPE)
{
    CLIENT_STATE();
    state.assertMutable();
    RELEASE_ASSERT(state.m_pendingNameSection);
    auto& names = state.m_pendingNameSection->functionNames;
    for (uint32_t i = 0; i < entries.size(); ++i) {
        const auto& e = entries[i];
        RELEASE_ASSERT(e.index < names.size());
        RELEASE_ASSERT(e.offset <= source.size() && e.length <= source.size() - e.offset);
        if (!copyBytesToName(source.subspan(e.offset, e.length), names[e.index]))
            return i;
    }
    return UINT32_MAX;
}

void WasmStreamingClientFacade::addBranchHintsBatch(std::span<const WasmBranchHintFunctionEntry> functions NOESCAPE, std::span<const WasmBranchHintEntry> entries NOESCAPE)
{
    CLIENT_STATE();
    state.assertMutable();
    if (!functions.empty())
        state.m_info.branchHints.reserveInitialCapacity(static_cast<unsigned>(functions.size()));
    for (const auto& fn : functions) {
        RELEASE_ASSERT(fn.start <= entries.size() && fn.count <= entries.size() - fn.start);
        BranchHintMap branchHintsForFunction;
        if (fn.count)
            branchHintsForFunction.reserveInitialCapacity(fn.count);
        for (const auto& entry : entries.subspan(fn.start, fn.count)) {
            RELEASE_ASSERT(entry.hint == WasmBranchHint::Unlikely || entry.hint == WasmBranchHint::Likely);
            branchHintsForFunction.add(entry.branchOffset, static_cast<BranchHint>(static_cast<uint8_t>(entry.hint)));
        }
        state.m_info.branchHints.add(fn.functionIndex, WTF::move(branchHintsForFunction));
    }
}

#undef CLIENT_STATE

// MARK: - StreamingParser

struct StreamingParser::SwiftState {
    WTF_MAKE_STRUCT_TZONE_ALLOCATED(SwiftState);
    explicit SwiftState(JSCSwift::WasmStreamingParserState&& initialState)
        : state(WTF::move(initialState))
    {
    }
    JSCSwift::WasmStreamingParserState state;
};

WTF_MAKE_STRUCT_TZONE_ALLOCATED_IMPL(StreamingParser::SwiftState);

#if ASSERT_ENABLED
static void dumpWasmSource(const Vector<uint8_t>& source)
{
    static int count = 0;
    const char8_t* file = Options::dumpWasmSourceFileName();
    if (!file)
        return;
    auto fileHandle = FileSystem::openFile(WTF::makeString(unsafeSpan(file), (count++), ".wasm"_s),
        FileSystem::FileOpenMode::Truncate,
        FileSystem::FileAccessPermission::All,
        { }, true);
    if (!fileHandle) {
        dataLogLn("Error dumping wasm");
        return;
    }
    dataLogLn("Dumping ", source.size(), " wasm source bytes to ", WTF::makeString(unsafeSpan(file), (count - 1), ".wasm"_s));
    fileHandle.write(source.span());
}
#endif

StreamingParser::StreamingParser(ModuleInformation& info, StreamingParserClient& client)
    : m_info(info)
    , m_client(client)
    , m_swiftState(WTF::makeUnique<SwiftState>(JSCSwift::wasmStreamingParserCreate()))
{
#if ASSERT_ENABLED
    dataLogLnIf(!!Options::dumpWasmSourceFileName(), "Wasm streaming parser created, capturing source.");
#else
    dataLogLnIf(!!Options::dumpWasmSourceFileName(), "Wasm streaming parser created, but we can only dump source in debug builds.");
#endif
}

StreamingParser::~StreamingParser() = default;

auto StreamingParser::addBytes(std::span<const uint8_t> bytes, IsEndOfStream isEndOfStream) -> State
{
#if ASSERT_ENABLED
    if (Options::dumpWasmSourceFileName())
        m_buffer.append(bytes);
#endif
    WasmStreamingClientState client(*this);
    auto state = JSCSwift::wasmStreamingParserAddBytes(m_swiftState->state, client, bytes, isEndOfStream == IsEndOfStream::Yes);
    RELEASE_ASSERT(state != WasmStreamingState::Finished || (m_finished && !m_failed));
    return toCxxStreamingState(state);
}

auto StreamingParser::finalize() -> State
{
#if ASSERT_ENABLED
    if (Options::dumpWasmSourceFileName()) {
        dataLogLn("Streaming parser reached end of stream.");
        dumpWasmSource(m_buffer);
    }
#endif
    WasmStreamingClientState client(*this);
    auto state = JSCSwift::wasmStreamingParserFinalize(m_swiftState->state, client);
    RELEASE_ASSERT(state != WasmStreamingState::Finished || (m_finished && !m_failed));
    return toCxxStreamingState(state);
}

String StreamingParser::errorMessage() const
{
    return crossThreadCopy(JSCSwift::wasmStreamingParserErrorMessage(m_swiftState->state));
}

void StreamingParser::reportError()
{
    JSCSwift::wasmStreamingParserReportError(m_swiftState->state);
}

} } // namespace JSC::Wasm

#endif // ENABLE(WEBASSEMBLY)
