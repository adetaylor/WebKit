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

#include "config.h"
#include "WasmFunctionBoundary.h"

#if ENABLE(WEBASSEMBLY)

#define WASM_FUNCTION_SINK_STATE_ONLY 1
#include "WasmFunctionParser.h" // NOLINT(build/include_order)
#undef WASM_FUNCTION_SINK_STATE_ONLY

#include "BytecodeGeneratorContext.h"
#include "JSBigIntSwiftDigits.h"
#include "Options.h"
#include "ParserSwiftTypes.h"
#include "TemporalSwiftBoundary.h"
#include "WasmFormat.h"
#include "WasmModuleInformation.h"
#include "WasmOpcodeCounter.h"
#include "WasmOps.h"
#include "WasmSwiftBoundary.h"
#include "WasmTypeDefinitionInlines.h"
#include "YarrErrorCode.h"
#include "YarrInterpreterSwiftTypes.h"
#include <wtf/StdLibExtras.h>
#include <wtf/StringPrintStream.h>
#include <wtf/text/MakeString.h>

#include "JSCSwift-Swift.h" // NOLINT(build/include_order)

namespace JSC::Wasm {

static_assert(std::is_base_of_v<WasmFunctionSinkFacade, WasmFunctionSinkState>);

namespace {

ALWAYS_INLINE WasmFunctionSinkState& sinkState(WasmFunctionSinkFacade& facade)
{
    return static_cast<WasmFunctionSinkState&>(facade);
}

ALWAYS_INLINE WasmFunctionRTTKind toWasmRTTKind(RTTKind kind)
{
    switch (kind) {
    case RTTKind::Function:
        return WasmFunctionRTTKind::Function;
    case RTTKind::Struct:
        return WasmFunctionRTTKind::Struct;
    case RTTKind::Array:
        return WasmFunctionRTTKind::Array;
    }
    RELEASE_ASSERT_NOT_REACHED();
}

ALWAYS_INLINE WasmFieldInfo packFieldInfo(WasmFunctionSinkState& state, const FieldType& field, uint32_t rttHandle, const RTT* anchor)
{
    WasmPackedType packedKind = WasmPackedType::None;
    if (field.type.is<PackedType>())
        packedKind = field.type.as<PackedType>() == PackedType::I8 ? WasmPackedType::I8 : WasmPackedType::I16;
    return WasmFieldInfo {
        state.packType(field.type.unpacked(), anchor),
        packedKind,
        static_cast<uint8_t>(field.mutability == Mutability::Mutable ? 1 : 0),
        static_cast<uint8_t>(isDefaultableType(field.type) ? 1 : 0),
        0,
        rttHandle,
    };
}

ALWAYS_INLINE size_t storeFormattedString(WasmFunctionSinkState& state, const String& text)
{
    auto ascii = text.ascii();
    state.setFormatBuffer(byteCast<uint8_t>(ascii.span()));
    return state.formatBuffer().size();
}

} // namespace

WasmFunctionSinkFacade::~WasmFunctionSinkFacade() = default;

bool parseWasmFunctionBodyWithSwift(WasmFunctionByteSpan bytes, const WasmFunctionContextInfo& contextInfo, WasmFunctionSinkFacade& sink)
{
    return JSCSwift::wasmParseFunctionBody(bytes, contextInfo, sink);
}

// MARK: - Batch, Side-Table, and Error Transfer

void WasmFunctionSinkFacade::appendAuxU32(std::span<const uint32_t> values NOESCAPE)
{
    if (values.empty())
        return;
    sinkState(*this).auxU32().append(values);
}

void WasmFunctionSinkFacade::clearAux()
{
    sinkState(*this).clearAux();
}

bool WasmFunctionSinkFacade::flushEvents(std::span<const WasmParsedEvent> events NOESCAPE)
{
    return sinkState(*this).flush(events);
}

void WasmFunctionSinkFacade::setSwiftError(std::span<const uint8_t> utf8Message NOESCAPE)
{
    sinkState(*this).setSwiftError(String::fromUTF8(utf8Message));
}

// MARK: - Module Type-Section / RTT / Signature Queries

WasmFunctionRTTSummary WasmFunctionSinkFacade::rttSummary(uint32_t typeSignatureIndex)
{
    auto& state = sinkState(*this);
    const auto& info = state.info();
    RELEASE_ASSERT(typeSignatureIndex < info.typeCount());
    const auto& rtt = info.rtt(TypeSignatureIndex(typeSignatureIndex));
    WasmFunctionRTTSummary out { toWasmRTTKind(rtt.kind()), 0, 0, state.internRTT(&rtt), 0, 0 };
    if (rtt.kind() == RTTKind::Function) {
        out.hasReturnedV128 = rtt.hasReturnedV128() ? 1 : 0;
        out.countA = rtt.argumentCount();
        out.countB = rtt.returnCount();
    } else if (rtt.kind() == RTTKind::Struct)
        out.countA = rtt.fieldCount();
    return out;
}

WasmTypeInfo WasmFunctionSinkFacade::rttSlotType(uint32_t typeSignatureIndex, uint32_t slotIndex, bool isReturn)
{
    auto& state = sinkState(*this);
    const RTT* rttPtr = nullptr;
    if (typeSignatureIndex == UINT32_MAX) {
        const auto& sig = state.functionSignature();
        RELEASE_ASSERT(sig.holdsRTT() && sig.rtt().kind() == RTTKind::Function);
        rttPtr = &sig.rtt();
    } else {
        const auto& info = state.info();
        RELEASE_ASSERT(typeSignatureIndex < info.typeCount());
        rttPtr = &info.rtt(TypeSignatureIndex(typeSignatureIndex));
        RELEASE_ASSERT(rttPtr->kind() == RTTKind::Function);
    }
    const auto& fn = rttPtr->functionPayload();
    if (isReturn) {
        RELEASE_ASSERT(slotIndex < fn.returnCount());
        const auto& slot = fn.returnSlot(slotIndex);
        return state.packType(slot.type, slot.rttAnchor.get());
    }
    RELEASE_ASSERT(slotIndex < fn.argumentCount());
    const auto& slot = fn.argumentSlot(slotIndex);
    return state.packType(slot.type, slot.rttAnchor.get());
}

WasmFieldInfo WasmFunctionSinkFacade::rttFieldInfo(uint32_t typeSignatureIndex, uint32_t fieldIndex)
{
    auto& state = sinkState(*this);
    const auto& info = state.info();
    RELEASE_ASSERT(typeSignatureIndex < info.typeCount());
    const auto& rtt = info.rtt(TypeSignatureIndex(typeSignatureIndex));
    if (fieldIndex == UINT32_MAX) {
        if (rtt.kind() != RTTKind::Array)
            return WasmFieldInfo { { }, WasmPackedType::None, 0, 0, 1, 0 };
        const auto& arr = rtt.arrayPayload();
        return packFieldInfo(state, arr.elementType(), state.internRTT(&rtt), arr.elementTypeAnchorPtr());
    }
    if (rtt.kind() != RTTKind::Struct)
        return WasmFieldInfo { { }, WasmPackedType::None, 0, 0, 1, 0 };
    const auto& st = rtt.structPayload();
    if (fieldIndex >= st.fieldCount())
        return WasmFieldInfo { { }, WasmPackedType::None, 0, 0, 2, 0 };
    const auto& entry = st.fieldEntry(fieldIndex);
    return packFieldInfo(state, entry.type, state.internRTT(&rtt), entry.rttAnchor.get());
}

// MARK: - Module Index-Space Queries

uint32_t WasmFunctionSinkFacade::indexSpaceQuery(uint8_t kind, uint32_t index)
{
    const auto& info = sinkState(*this).info();
    switch (kind) {
    case 0:
        RELEASE_ASSERT(index < info.functionIndexSpaceSize());
        return info.typeSignatureIndexFromFunctionIndexSpace(FunctionSpaceIndex(index)).rawIndex();
    case 1:
        RELEASE_ASSERT(index < info.functionIndexSpaceSize());
        return info.isDeclaredFunction(FunctionSpaceIndex(index)) ? 1u : 0u;
    case 2:
        RELEASE_ASSERT(index < info.exceptionIndexSpaceSize());
        return info.typeSignatureIndexFromExceptionIndexSpace(index).rawIndex();
    case 3:
        RELEASE_ASSERT(index < info.memoryCount());
        return info.memory(static_cast<uint8_t>(index)).isMemory64() ? 1u : 0u;
    default:
        RELEASE_ASSERT_NOT_REACHED();
    }
}

WasmTableInfo WasmFunctionSinkFacade::tableInfo(uint32_t tableIndex)
{
    auto& state = sinkState(*this);
    const auto& info = state.info();
    RELEASE_ASSERT(tableIndex < info.tableCount());
    const auto& table = info.table(tableIndex);
    return WasmTableInfo {
        state.packType(table.wasmType()),
        static_cast<uint8_t>(table.addressType().is64Bit() ? 1 : 0),
        static_cast<uint8_t>(table.type() == TableElementType::Funcref ? 1 : 0),
        { 0, 0 },
    };
}

WasmGlobalInfo WasmFunctionSinkFacade::globalInfo(uint32_t globalIndex)
{
    auto& state = sinkState(*this);
    const auto& info = state.info();
    RELEASE_ASSERT(globalIndex < info.globals.size());
    const auto& global = info.globals[globalIndex];
    return WasmGlobalInfo {
        state.packType(global.type),
        static_cast<uint8_t>(global.mutability == Mutability::Mutable ? 1 : 0),
        static_cast<uint8_t>(global.bindingMode),
        { 0, 0 },
    };
}

WasmTypeInfo WasmFunctionSinkFacade::elementType(uint32_t elementIndex)
{
    auto& state = sinkState(*this);
    const auto& info = state.info();
    RELEASE_ASSERT(elementIndex < info.elementCount());
    return state.packType(info.elements[elementIndex].elementType);
}

// MARK: - Subtyping, Counters, and Side Effects

bool WasmFunctionSinkFacade::isSubtype(WasmTypeInfo sub, WasmTypeInfo sup)
{
    if (sub.kind == sup.kind && sub.heapKind == sup.heapKind && sub.rttHandle == sup.rttHandle)
        return true;
    TypeKind subKind = static_cast<TypeKind>(sub.kind);
    TypeKind supKind = static_cast<TypeKind>(sup.kind);
    if ((subKind != TypeKind::Ref && subKind != TypeKind::RefNull)
        || (supKind != TypeKind::Ref && supKind != TypeKind::RefNull))
        return false;
    if (subKind == TypeKind::RefNull && supKind == TypeKind::Ref)
        return false;

    const auto& state = sinkState(*this);
    if (sub.rttHandle && sup.rttHandle) {
        if (sub.rttHandle == sup.rttHandle)
            return true;
        const RTT* subRTT = state.rttForHandle(sub.rttHandle);
        const RTT* supRTT = state.rttForHandle(sup.rttHandle);
        return subRTT->isSubRTT(*supRTT);
    }
    if (sub.rttHandle) {
        const RTT* subRTT = state.rttForHandle(sub.rttHandle);
        switch (static_cast<TypeKind>(sup.heapKind)) {
        case TypeKind::Anyref:
        case TypeKind::Eqref:
            return subRTT->kind() != RTTKind::Function;
        case TypeKind::Arrayref:
            return subRTT->kind() == RTTKind::Array;
        case TypeKind::Structref:
            return subRTT->kind() == RTTKind::Struct;
        case TypeKind::Funcref:
            return subRTT->kind() == RTTKind::Function;
        default:
            return false;
        }
    }
    if (sup.rttHandle) {
        const RTT* supRTT = state.rttForHandle(sup.rttHandle);
        TypeKind subHeap = static_cast<TypeKind>(sub.heapKind);
        if (subHeap == TypeKind::Noneref)
            return supRTT->kind() != RTTKind::Function;
        if (subHeap == TypeKind::Nofuncref)
            return supRTT->kind() == RTTKind::Function;
        return false;
    }
    return JSC::Wasm::isSubtype(state.unpackValidatedType(sub), state.unpackValidatedType(sup));
}

void WasmFunctionSinkFacade::markUsesExceptions(bool isModern)
{
    auto& info = sinkState(*this).info();
    if (isModern)
        info.m_usesModernExceptions.storeRelaxed(true);
    else
        info.m_usesLegacyExceptions.storeRelaxed(true);
}

void WasmFunctionSinkFacade::incrementOpcodeCount(uint8_t prefix, uint32_t opcode)
{
    switch (prefix) {
    case 0: {
        OpType op = static_cast<OpType>(opcode);
        RELEASE_ASSERT(opcode <= UINT8_MAX && isRegisteredBaseOpcode(op) && opcode < countNumberOfWasmBaseOpcodes().second);
#if ENABLE(B3_JIT)
        WasmOpcodeCounter::singleton().increment(op);
#endif
        return;
    }
    case 0xFB: {
        ExtGCOpType op = static_cast<ExtGCOpType>(opcode);
        RELEASE_ASSERT(isRegisteredGCOpcode(op) && static_cast<uint8_t>(op) < countNumberOfWasmGCOpcodes().second);
#if ENABLE(B3_JIT)
        WasmOpcodeCounter::singleton().increment(op);
#endif
        return;
    }
    case 0xFD: {
        ExtSIMDOpType op = static_cast<ExtSIMDOpType>(opcode);
        RELEASE_ASSERT(isRegisteredWasmExtendedSIMDOpcode(op));
        // countNumberOfWasmExtendedSIMDOpcodes().second truncates to 20 via uint8_t overflow in
        // WasmTypeDefinition.h, so m_extendedSIMDOpcodeCounter only has 20 elements; clamp before indexing.
#if ENABLE(B3_JIT)
        if (static_cast<uint8_t>(op) < countNumberOfWasmExtendedSIMDOpcodes().second)
            WasmOpcodeCounter::singleton().increment(op);
#endif
        return;
    }
    case 0xFE: {
        ExtAtomicOpType op = static_cast<ExtAtomicOpType>(opcode);
        RELEASE_ASSERT(isRegisteredExtenedAtomicOpcode(op) && static_cast<uint8_t>(op) < countNumberOfWasmExtendedAtomicOpcodes().second);
#if ENABLE(B3_JIT)
        WasmOpcodeCounter::singleton().increment(op);
#endif
        return;
    }
    default:
        RELEASE_ASSERT_NOT_REACHED();
    }
}

void WasmFunctionSinkFacade::breakpointTrapIfValidateCrashEnabled()
{
    if (ASSERT_ENABLED && Options::crashOnFailedWasmValidate())
        WTFBreakpointTrap();
}

// MARK: - Cold Error-Path Formatting

size_t WasmFunctionSinkFacade::formatError(uint8_t kind, uint32_t argA, uint64_t argB)
{
    auto& state = sinkState(*this);
    StringPrintStream out;
    switch (kind) {
    case 0: {
        // Format concrete RTT references by resolving their module type index.
        const auto& info = state.info();
        Type type = state.unpackValidatedTypeFromU64(argB);
        const RTT* rtt = TypeInformation::tryGetRTTUnretained(type.index());
        out.print("(ref "_s, type.isNullable() ? "null "_s : ""_s,
            rtt && rtt->kind() == RTTKind::Function ? "<func:"_s : rtt && rtt->kind() == RTTKind::Array ? "<array:"_s : "<struct:"_s);
        for (uint32_t i = 0; i < info.typeCount(); ++i) {
            if (info.rtt(TypeSignatureIndex(i)).asTypeIndex() == type.index()) {
                out.print(i);
                break;
            }
        }
        out.print(">)"_s);
        return storeFormattedString(state, out.toString());
    }
    case 1: {
        BlockSignature sig = (argA == 0x100u && argB == UINT32_MAX)
            ? BlockSignature { state.functionSignature() }
            : state.unpackValidatedBlockSig(argA, argB);
        out.print(sig);
        return storeFormattedString(state, out.toString());
    }
    case 2: {
        OpType op = static_cast<OpType>(argA);
        RELEASE_ASSERT(argA <= UINT8_MAX && isRegisteredBaseOpcode(op));
        return storeFormattedString(state, makeString(op));
    }
    default:
        RELEASE_ASSERT_NOT_REACHED();
    }
}

uint8_t WasmFunctionSinkFacade::formatBufferByte(size_t index)
{
    auto span = sinkState(*this).formatBuffer();
    RELEASE_ASSERT(index < span.size());
    return span[index];
}

} // namespace JSC::Wasm

#endif // ENABLE(WEBASSEMBLY)
