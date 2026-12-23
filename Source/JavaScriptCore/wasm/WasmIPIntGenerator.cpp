/*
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
#include "WasmIPIntGenerator.h"

#if ENABLE(WEBASSEMBLY)

#include "BytecodeGeneratorContext.h"
#include "JSBigIntSwiftDigits.h"
#include "ParserSwiftTypes.h"
#include "TemporalSwiftBoundary.h"
#include "WasmCallingConvention.h"
#include "WasmFunctionBoundary.h"
#include "WasmFunctionIPIntMetadataGenerator.h"
#include "WasmFunctionParser.h"
#include "WasmHandlerInfo.h"
#include "WasmModuleDebugInfo.h"
#include "WasmModuleInformation.h"
#include "WasmSwiftBoundary.h"
#include "WasmTypeDefinitionInlines.h"
#include "YarrErrorCode.h"
#include "YarrInterpreterSwiftTypes.h"
#include <algorithm>
#include <bit>
#include <cstddef>
#include <wtf/DataLog.h>
#include <wtf/TZoneMallocInlines.h>

#include "JSCSwift-Swift.h" // NOLINT(build/include_order)

namespace JSC { namespace Wasm {

WTF_MAKE_TZONE_ALLOCATED_IMPL(FunctionIPIntMetadataGenerator);

// Layout and constant assertions mirrored in WasmIPIntGenerator.swift.
static_assert(std::endian::native == std::endian::little);
static_assert(sizeof(const RTT*) == 8 && sizeof(Register) == 8 && stackAlignmentBytes() == 16 && sizeof(CallerFrameAndPC) == 16 && WasmCallingConvention::headerIncludingThisSizeInBytes(CallRole::Caller) == 32);
static_assert(FunctionIPIntMetadataGenerator::numTrackedHotLocals == 6 && FunctionIPIntMetadataGenerator::minimumHotLocalScore == 4 && FunctionIPIntMetadataGenerator::noHotLocal == UINT32_MAX);
static_assert(!static_cast<uint8_t>(HandlerType::Catch) && static_cast<uint8_t>(HandlerType::CatchAll) == 1 && static_cast<uint8_t>(HandlerType::Delegate) == 2 && static_cast<uint8_t>(HandlerType::TryTableCatch) == 3 && static_cast<uint8_t>(HandlerType::TryTableCatchRef) == 4 && static_cast<uint8_t>(HandlerType::TryTableCatchAll) == 5 && static_cast<uint8_t>(HandlerType::TryTableCatchAllRef) == 6);
static_assert(sizeof(IPInt::InstructionLengthMetadata) == 1 && sizeof(IPInt::ThrowMetadata) == 4 && sizeof(IPInt::RethrowMetadata) == 4 && sizeof(IPInt::CatchMetadata) == 4 && sizeof(IPInt::SwitchMetadata) == 4);
static_assert(sizeof(IPInt::BlockMetadata) == 8 && !offsetof(IPInt::BlockMetadata, deltaPC) && offsetof(IPInt::BlockMetadata, deltaMC) == 4);
static_assert(sizeof(IPInt::IfMetadata) == 9 && !offsetof(IPInt::IfMetadata, elseDeltaPC) && offsetof(IPInt::IfMetadata, elseDeltaMC) == 4 && offsetof(IPInt::IfMetadata, instructionLength) == 8);
static_assert(sizeof(IPInt::BranchTargetMetadata) == 12 && !offsetof(IPInt::BranchTargetMetadata, block) && offsetof(IPInt::BranchTargetMetadata, toPop) == 8 && offsetof(IPInt::BranchTargetMetadata, toKeep) == 10);
static_assert(sizeof(IPInt::BranchMetadata) == 13 && !offsetof(IPInt::BranchMetadata, target) && offsetof(IPInt::BranchMetadata, instructionLength) == 12);
static_assert(sizeof(IPInt::GlobalMetadata) == 7 && !offsetof(IPInt::GlobalMetadata, index) && offsetof(IPInt::GlobalMetadata, instructionLength) == 4 && offsetof(IPInt::GlobalMetadata, bindingMode) == 5 && offsetof(IPInt::GlobalMetadata, isRef) == 6);
static_assert(sizeof(IPInt::TableAccessMetadata) == 5 && sizeof(IPInt::RefFuncMetadata) == 5 && sizeof(IPInt::ElemDropMetadata) == 5 && sizeof(IPInt::DataAccessMetadata) == 5 && sizeof(IPInt::TableFillMetadata) == 5 && sizeof(IPInt::TableGrowMetadata) == 5);
static_assert(sizeof(IPInt::MemorySizeMetadata) == 2 && sizeof(IPInt::MemoryGrowMetadata) == 2 && sizeof(IPInt::MemoryFillMetadata) == 2 && sizeof(IPInt::MemoryCopyMetadata) == 3);
static_assert(sizeof(IPInt::MemoryInitMetadata) == 6 && !offsetof(IPInt::MemoryInitMetadata, memoryIndex) && offsetof(IPInt::MemoryInitMetadata, dataIndex) == 1 && offsetof(IPInt::MemoryInitMetadata, instructionLength) == 5);
static_assert(sizeof(IPInt::AtomicMemoryAccessMetadata) == 10 && !offsetof(IPInt::AtomicMemoryAccessMetadata, memoryIndex) && offsetof(IPInt::AtomicMemoryAccessMetadata, offset) == 1 && offsetof(IPInt::AtomicMemoryAccessMetadata, instructionLength) == 9);
static_assert(sizeof(IPInt::TableInitMetadata) == 9 && !offsetof(IPInt::TableInitMetadata, elementIndex) && offsetof(IPInt::TableInitMetadata, tableIndex) == 4 && offsetof(IPInt::TableInitMetadata, instructionLength) == 8);
static_assert(sizeof(IPInt::TableCopyMetadata) == 9 && !offsetof(IPInt::TableCopyMetadata, dstTableIndex) && offsetof(IPInt::TableCopyMetadata, srcTableIndex) == 4 && offsetof(IPInt::TableCopyMetadata, instructionLength) == 8);
static_assert(sizeof(IPInt::CallSignatureMetadata) == 16 && !offsetof(IPInt::CallSignatureMetadata, rtt) && offsetof(IPInt::CallSignatureMetadata, stackFrameSize) == 8 && offsetof(IPInt::CallSignatureMetadata, numExtraResults) == 12 && offsetof(IPInt::CallSignatureMetadata, numArguments) == 14);
static_assert(sizeof(IPInt::CallMetadata) == 25 && !offsetof(IPInt::CallMetadata, length) && offsetof(IPInt::CallMetadata, callProfileIndex) == 1 && offsetof(IPInt::CallMetadata, functionIndex) == 5 && offsetof(IPInt::CallMetadata, signature) == 9);
static_assert(sizeof(IPInt::TailCallMetadata) == 21 && !offsetof(IPInt::TailCallMetadata, length) && offsetof(IPInt::TailCallMetadata, callProfileIndex) == 1 && offsetof(IPInt::TailCallMetadata, functionIndex) == 5 && offsetof(IPInt::TailCallMetadata, rtt) == 9 && offsetof(IPInt::TailCallMetadata, callerStackArgSize) == 17);
static_assert(sizeof(IPInt::CallIndirectMetadata) == 25 && !offsetof(IPInt::CallIndirectMetadata, length) && offsetof(IPInt::CallIndirectMetadata, callProfileIndex) == 1 && offsetof(IPInt::CallIndirectMetadata, tableIndex) == 5 && offsetof(IPInt::CallIndirectMetadata, signature) == 9);
static_assert(sizeof(IPInt::TailCallIndirectMetadata) == 21 && !offsetof(IPInt::TailCallIndirectMetadata, length) && offsetof(IPInt::TailCallIndirectMetadata, callProfileIndex) == 1 && offsetof(IPInt::TailCallIndirectMetadata, tableIndex) == 5 && offsetof(IPInt::TailCallIndirectMetadata, rtt) == 9 && offsetof(IPInt::TailCallIndirectMetadata, callerStackArgSize) == 17);
static_assert(sizeof(IPInt::CallRefMetadata) == 21 && !offsetof(IPInt::CallRefMetadata, length) && offsetof(IPInt::CallRefMetadata, callProfileIndex) == 1 && offsetof(IPInt::CallRefMetadata, signature) == 5);
static_assert(sizeof(IPInt::TailCallRefMetadata) == 17 && !offsetof(IPInt::TailCallRefMetadata, length) && offsetof(IPInt::TailCallRefMetadata, callProfileIndex) == 1 && offsetof(IPInt::TailCallRefMetadata, rtt) == 5 && offsetof(IPInt::TailCallRefMetadata, callerStackArgSize) == 13);
static_assert(sizeof(IPInt::StructNewMetadata) == 7 && !offsetof(IPInt::StructNewMetadata, type) && offsetof(IPInt::StructNewMetadata, params) == 4 && offsetof(IPInt::StructNewMetadata, length) == 6);
static_assert(sizeof(IPInt::StructNewDefaultMetadata) == 5 && sizeof(IPInt::StructGetSetMetadata) == 5 && sizeof(IPInt::ArrayNewMetadata) == 5 && sizeof(IPInt::ArrayGetSetMetadata) == 5 && sizeof(IPInt::ArrayInitDataMetadata) == 5 && sizeof(IPInt::ArrayInitElemMetadata) == 5);
static_assert(sizeof(IPInt::ArrayNewFixedMetadata) == 9 && !offsetof(IPInt::ArrayNewFixedMetadata, type) && offsetof(IPInt::ArrayNewFixedMetadata, arraySize) == 4 && offsetof(IPInt::ArrayNewFixedMetadata, length) == 8 && sizeof(IPInt::ArrayNewDataMetadata) == 9 && sizeof(IPInt::ArrayNewElemMetadata) == 9);
static_assert(sizeof(IPInt::RefTestCastMetadata) == 6 && !offsetof(IPInt::RefTestCastMetadata, toHeapType) && offsetof(IPInt::RefTestCastMetadata, length) == 4 && offsetof(IPInt::RefTestCastMetadata, allowNull) == 5);

// FIXME: Move IPInt metadata commit and entry glue to Swift when FunctionIPIntMetadataGenerator, WasmCallingConvention, and WasmIPIntPlan move to Swift.
struct IPIntMetadataCommitContext {
    ModuleInformation& info;
    FunctionIPIntMetadataGenerator& target;
};

void WasmFunctionSinkFacade::commitIPIntMetadata(WasmIPIntMetadataHeader header, std::span<const uint8_t> metadata NOESCAPE, std::span<const uint8_t> localInitBytecode NOESCAPE, std::span<const uint32_t> callTargets NOESCAPE, std::span<const WasmIPIntRTTFixup> rttFixups NOESCAPE, std::span<const WasmIPIntOSREntry> osrEntries NOESCAPE, std::span<const WasmIPIntExceptionHandler> handlers NOESCAPE)
{
    auto& sink = static_cast<WasmFunctionSinkState&>(*this);
    auto* ctx = static_cast<IPIntMetadataCommitContext*>(sink.takeIPIntCommitTarget());
    RELEASE_ASSERT(ctx);
    auto& dst = ctx->target;

    dst.m_bytecodeOffset = header.bytecodeOffset;
    RELEASE_ASSERT(header.bytecodeSize <= dst.m_bytecode.size());
    dst.m_bytecode = dst.m_bytecode.first(header.bytecodeSize);
    dst.m_maxFrameSizeInV128 = header.maxFrameSizeInV128;
    dst.m_maxCalleeStackSize = header.maxCalleeStackSize;
    dst.m_numLocals = header.numLocals;
    dst.m_numAlignedRethrowSlots = header.numAlignedRethrowSlots;
    std::copy_n(header.hotLocals, FunctionIPIntMetadataGenerator::numTrackedHotLocals, dst.m_hotLocals.begin());

    dst.m_metadata.append(metadata);
    if (!rttFixups.empty()) {
        auto dstBytes = dst.m_metadata.mutableSpan();
        for (const auto& fixup : rttFixups) {
            uintptr_t bits = std::bit_cast<uintptr_t>(sink.rttForHandle(fixup.rttHandle));
            RELEASE_ASSERT(sizeof(bits) <= dstBytes.size() && fixup.metadataOffset <= dstBytes.size() - sizeof(bits));
            for (size_t i = 0; i < sizeof(bits); ++i)
                dstBytes[fixup.metadataOffset + i] = static_cast<uint8_t>(bits >> (i * 8));
        }
    }

    dst.m_localInitBytecode.append(localInitBytecode);

    dst.m_callTargets.reserveInitialCapacity(callTargets.size());
    for (uint32_t rawTarget : callTargets) {
        if (rawTarget == UINT32_MAX)
            dst.m_callTargets.constructAndAppend();
        else {
            RELEASE_ASSERT(rawTarget < ctx->info.functionIndexSpaceSize());
            dst.m_callTargets.constructAndAppend(rawTarget);
        }
    }

    for (const auto& entry : osrEntries) {
        RELEASE_ASSERT(entry.pcKey && entry.pcKey != UINT32_MAX);
        dst.m_tierUpCounter.add(entry.pcKey, IPIntTierUpCounter::OSREntryData { entry.loopIndex, entry.numberOfStackValues, entry.tryDepth });
    }

    dst.m_exceptionHandlers.reserveInitialCapacity(handlers.size());
    for (const auto& handler : handlers) {
        RELEASE_ASSERT(handler.type <= static_cast<uint8_t>(HandlerType::TryTableCatchAllRef));
        dst.m_exceptionHandlers.constructAndAppend(static_cast<HandlerType>(handler.type), handler.start, handler.end, handler.target, handler.targetMetadata, handler.tryDepth, handler.exceptionIndexOrDelegateTarget);
    }

    if (header.usesSIMD)
        ctx->info.markUsesSIMD(dst.m_functionIndex);
    ctx->info.doneSeeingFunction(dst.m_functionIndex);
}

void WasmFunctionSinkFacade::commitDebugInfo(std::span<const uint32_t> instructionStarts NOESCAPE, std::span<const uint64_t> nextInstructionPairs NOESCAPE, std::span<const WasmTypeInfo> localTypes NOESCAPE)
{
    auto& sink = static_cast<WasmFunctionSinkState&>(*this);
    auto* dst = static_cast<FunctionDebugInfo*>(sink.takeDebugInfoCommitTarget());
    RELEASE_ASSERT(dst);
#if ENABLE(WEBASSEMBLY_DEBUGGER)
    for (uint32_t start : instructionStarts) {
        RELEASE_ASSERT(start && start != UINT32_MAX);
        dst->addInstructionStart(start);
    }
    for (uint64_t pair : nextInstructionPairs) {
        uint32_t from = static_cast<uint32_t>(pair >> 32);
        uint32_t to = static_cast<uint32_t>(pair & 0xFFFFFFFFu);
        RELEASE_ASSERT(from && from != UINT32_MAX && to && to != UINT32_MAX);
        dst->addNextInstruction(from, to);
    }
    dst->locals.reserveCapacity(dst->locals.size() + localTypes.size());
    for (const auto& typeInfo : localTypes)
        dst->locals.append(sink.unpackValidatedType(typeInfo));
#else
    UNUSED_PARAM(sink);
    UNUSED_PARAM(dst);
    UNUSED_PARAM(instructionStarts);
    UNUSED_PARAM(nextInstructionPairs);
    UNUSED_PARAM(localTypes);
#endif
}

static int32_t prepareIPIntSignatureAndStackSize(const RTT& signature)
{
    const CallInformation callCC = wasmCallingConvention().callInformationFor(signature, CallRole::Callee);
    signature.ensureArgumINTBytecode(callCC);
    signature.ensureUINTBytecode(callCC);
    ASSERT(callCC.headerAndArgumentStackSizeInBytes >= callCC.headerIncludingThisSizeInBytes);
    size_t argAndResultsBytes = WTF::roundUpToMultipleOf<stackAlignmentBytes()>(callCC.headerAndArgumentStackSizeInBytes) - callCC.headerIncludingThisSizeInBytes;
    ASSERT(!Options::useWasmIPInt() || !(argAndResultsBytes % 16));
    return safeCast<int32_t>(argAndResultsBytes);
}

std::expected<std::unique_ptr<FunctionIPIntMetadataGenerator>, String> parseAndCompileMetadata(std::span<const uint8_t> function, const RTT& signature, ModuleInformation& info, FunctionCodeIndex functionIndex)
{
    auto metadata = WTF::makeUnique<FunctionIPIntMetadataGenerator>(functionIndex, function);
    BlockSignature blockSignature { signature };
    WasmFunctionContextInfo contextInfo = makeWasmFunctionContextInfo(info, blockSignature, WasmFunctionContextFlagValidateFunctionBodySize);
    int32_t argumentAndResultsStackSize = prepareIPIntSignatureAndStackSize(signature);
    uint32_t functionStartByteOffset = safeCast<uint32_t>(info.functions[functionIndex].start);

    IPIntMetadataCommitContext commitContext { info, *metadata };
    WasmFunctionSinkState sink(info, blockSignature, &commitContext, WasmFunctionSinkState::CommitTargetKind::IPIntMetadata);

    const auto& cc = wasmCallingConvention();
    bool ok = JSCSwift::wasmParseAndCompileIPInt(function, contextInfo, argumentAndResultsStackSize, functionStartByteOffset, safeCast<uint8_t>(cc.gprArgs.size()), safeCast<uint8_t>(cc.fprArgs.size()), static_cast<WasmFunctionSinkFacade&>(sink));
    if (!ok || sink.failed()) [[unlikely]]
        return makeUnexpected(sink.takeSwiftError());

    return metadata;
}

void parseForDebugInfo(std::span<const uint8_t> function, const RTT& signature, ModuleInformation& info, FunctionCodeIndex functionIndex, FunctionDebugInfo& debugInfo)
{
    BlockSignature blockSignature { signature };
    WasmFunctionContextInfo contextInfo = makeWasmFunctionContextInfo(info, blockSignature, WasmFunctionContextFlagValidateFunctionBodySize);
    int32_t argumentAndResultsStackSize = prepareIPIntSignatureAndStackSize(signature);
    uint32_t functionStartByteOffset = safeCast<uint32_t>(info.functions[functionIndex].start);

    WasmFunctionSinkState sink(info, blockSignature, &debugInfo, WasmFunctionSinkState::CommitTargetKind::DebugInfo);

    const auto& cc = wasmCallingConvention();
    bool ok = JSCSwift::wasmParseForDebugInfo(function, contextInfo, argumentAndResultsStackSize, functionStartByteOffset, safeCast<uint8_t>(cc.gprArgs.size()), safeCast<uint8_t>(cc.fprArgs.size()), static_cast<WasmFunctionSinkFacade&>(sink));
    if (!ok || sink.failed()) [[unlikely]] {
        WTF::dataLogLn("Failed to parse for debug info:", sink.takeSwiftError());
        RELEASE_ASSERT_NOT_REACHED();
    }
}

} } // namespace JSC::Wasm

#endif // ENABLE(WEBASSEMBLY)
