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
 * PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL APPLE INC. OR
 * CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
 * EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
 * PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
 * PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
 * OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
 * OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

#pragma once

#include "WasmFunctionBoundary.h"
#include "WasmOps.h"
#include <wtf/Platform.h>

#if ENABLE(WEBASSEMBLY)

#include "Options.h"
#include "WasmFormat.h"
#include "WasmLimits.h"
#include "WasmModuleInformation.h"
#include "WasmTypeDefinitionInlines.h" // NOLINT(build-speed/inlines)
#include <array>
#include <wtf/Vector.h>

#ifndef WASM_FUNCTION_SINK_STATE_ONLY
#include "AirArg.h"
#include "WasmOpcodeCounter.h"
#include <wtf/DataLog.h>
#include <wtf/ListDump.h>
#include <wtf/TZoneMalloc.h>
#include <wtf/text/MakeString.h>
#endif

namespace JSC { namespace Wasm {

ALWAYS_INLINE WasmTypeInfo unpackWasmTypeInfoFromU64(uint64_t packed)
{
    WasmTypeInfo info;
    info.kind = static_cast<int8_t>(static_cast<uint8_t>(packed & 0xFFu));
    info.heapKind = static_cast<int8_t>(static_cast<uint8_t>((packed >> 8) & 0xFFu));
    info.reserved = static_cast<uint16_t>((packed >> 16) & 0xFFFFu);
    info.rttHandle = static_cast<uint32_t>(packed >> 32);
    return info;
}

// Concrete stack-only state derived from the empty-base WasmFunctionSinkFacade.
// Constructed on the stack for the duration of a single Swift function-body parse.
// Owns the per-sink interned RTT handle table so raw const RTT* pointers never cross into Swift.
class WasmFunctionSinkState final : public WasmFunctionSinkFacade {
    WTF_MAKE_NONCOPYABLE(WasmFunctionSinkState);
    WTF_MAKE_NONMOVABLE(WasmFunctionSinkState);
    WTF_FORBID_HEAP_ALLOCATION;
public:
    using FlushFn = bool (*)(void*, WasmFunctionSinkState&, std::span<const WasmParsedEvent>, std::span<const uint32_t>);

    enum class CommitTargetKind : uint8_t {
        None,
        IPIntMetadata,
        DebugInfo,
    };

    WasmFunctionSinkState(const ModuleInformation& info, const BlockSignature& signature, void* parser, FlushFn flushFn)
        : m_info(info)
        , m_functionSignature(signature)
        , m_parser(parser)
        , m_flushFn(flushFn)
    {
        RELEASE_ASSERT(m_flushFn);
    }

    WasmFunctionSinkState(const ModuleInformation& info, const BlockSignature& signature, void* commitTarget, CommitTargetKind commitTargetKind)
        : m_info(info)
        , m_functionSignature(signature)
        , m_commitTargetKind(commitTargetKind)
        , m_parser(commitTarget)
    {
        RELEASE_ASSERT(m_commitTargetKind != CommitTargetKind::None && m_parser);
    }

    const ModuleInformation& info() const { return m_info; }
    const BlockSignature& functionSignature() const { return m_functionSignature; }
    bool failed() const { return m_failed; }

    Vector<uint32_t, 16>& auxU32() { return m_auxU32; }
    void clearAux()
    {
        m_auxU32.shrink(0);
    }

    // Deduplicates canonical const RTT* pointers into 1-based handles so equal canonical RTTs
    // always produce identical WasmTypeInfo values in Swift.
    uint32_t internRTT(const RTT* rtt)
    {
        RELEASE_ASSERT(rtt != nullptr);
        for (size_t i = 0; i < m_rttHandles.size(); ++i) {
            if (m_rttHandles[i] == rtt)
                return static_cast<uint32_t>(i + 1);
        }
        RELEASE_ASSERT(m_rttHandles.size() < UINT32_MAX);
        m_rttHandles.append(rtt);
        return static_cast<uint32_t>(m_rttHandles.size());
    }

    const RTT* rttForHandle(uint32_t handle) const
    {
        RELEASE_ASSERT(handle && handle <= m_rttHandles.size());
        const RTT* rtt = m_rttHandles[handle - 1];
        RELEASE_ASSERT(rtt);
        return rtt;
    }

    WasmTypeInfo packType(Type type, const RTT* knownRTT = nullptr)
    {
        if (type.isRef() || type.isRefNull()) {
            if (isAbstractTypeIndex(type.index())) {
                return WasmTypeInfo {
                    static_cast<int8_t>(type.kind()),
                    static_cast<int8_t>(typeIndexAsTypeKind(type.index())),
                    0,
                    0,
                };
            }
            if (knownRTT) {
                return WasmTypeInfo {
                    static_cast<int8_t>(type.kind()),
                    0,
                    0,
                    internRTT(knownRTT),
                };
            }
            const RTT* rtt = TypeInformation::tryGetRTTUnretained(type.index());
            return WasmTypeInfo {
                static_cast<int8_t>(type.kind()),
                0,
                0,
                rtt ? internRTT(rtt) : 0,
            };
        }
        return WasmTypeInfo {
            static_cast<int8_t>(type.kind()),
            0,
            0,
            0,
        };
    }

    Type unpackValidatedType(WasmTypeInfo info) const
    {
        RELEASE_ASSERT(!info.reserved);
        TypeKind kind = static_cast<TypeKind>(info.kind);
        switch (kind) {
        case TypeKind::I32:
        case TypeKind::I64:
        case TypeKind::F32:
        case TypeKind::F64:
        case TypeKind::V128:
        case TypeKind::Void:
            RELEASE_ASSERT(!info.heapKind && !info.rttHandle);
            return Type { kind, invalidTypeIndex };
        case TypeKind::Ref:
        case TypeKind::RefNull:
            if (!info.rttHandle) {
                RELEASE_ASSERT(isValidHeapTypeKind(info.heapKind));
                return Type { kind, typeIndexFromTypeKind(static_cast<TypeKind>(info.heapKind)) };
            }
            RELEASE_ASSERT(!info.heapKind);
            RELEASE_ASSERT(info.rttHandle <= m_rttHandles.size());
            RELEASE_ASSERT(m_rttHandles[info.rttHandle - 1]);
            return Type { kind, m_rttHandles[info.rttHandle - 1]->asTypeIndex() };
        default:
            RELEASE_ASSERT_NOT_REACHED();
        }
    }

    Type unpackValidatedTypeFromU64(uint64_t packed) const
    {
        return unpackValidatedType(unpackWasmTypeInfoFromU64(packed));
    }

    BlockSignature unpackValidatedBlockSig(uint32_t sigHeader, uint64_t sigPayload) const
    {
        if (sigHeader & 0x100u) {
            RELEASE_ASSERT(sigHeader == 0x100u);
            RELEASE_ASSERT(sigPayload < m_info.typeCount());
            const RTT& rtt = m_info.rtt(TypeSignatureIndex(static_cast<uint32_t>(sigPayload)));
            RELEASE_ASSERT(rtt.kind() == RTTKind::Function);
            return BlockSignature { rtt };
        }
        RELEASE_ASSERT(sigHeader == 0u);
        return BlockSignature { unpackValidatedTypeFromU64(sigPayload) };
    }

    bool flush(std::span<const WasmParsedEvent> events)
    {
        RELEASE_ASSERT(!m_failed && m_flushFn);
        bool ok = m_flushFn(m_parser, *this, events, m_auxU32.span());
        if (!ok)
            m_failed = true;
        return ok;
    }

    void* takeIPIntCommitTarget()
    {
        RELEASE_ASSERT(!m_flushFn && m_commitTargetKind == CommitTargetKind::IPIntMetadata);
        m_commitTargetKind = CommitTargetKind::None;
        return std::exchange(m_parser, nullptr);
    }

    void* takeDebugInfoCommitTarget()
    {
        RELEASE_ASSERT(!m_flushFn && m_commitTargetKind == CommitTargetKind::DebugInfo);
        m_commitTargetKind = CommitTargetKind::None;
        return std::exchange(m_parser, nullptr);
    }

    void setSwiftError(String&& error) { m_swiftError = WTF::move(error); }
    String takeSwiftError() { return WTF::move(m_swiftError); }
    void setFormatBuffer(std::span<const uint8_t> bytes)
    {
        m_formatBuffer.shrink(0);
        m_formatBuffer.append(bytes);
    }
    std::span<const uint8_t> formatBuffer() const { return m_formatBuffer.span(); }

private:
    const ModuleInformation& m_info;
    const BlockSignature& m_functionSignature;
    bool m_failed { false };
    CommitTargetKind m_commitTargetKind { CommitTargetKind::None };
    void* m_parser;
    FlushFn m_flushFn { nullptr };
    Vector<const RTT*, 32> m_rttHandles;
    Vector<uint32_t, 16> m_auxU32;
    String m_swiftError;
    Vector<uint8_t> m_formatBuffer;
};

#ifndef WASM_FUNCTION_SINK_STATE_ONLY

#if ENABLE(B3_JIT)
struct WasmSimdOpDesc {
    SIMDLaneOperation op { SIMDLaneOperation::Not };
    SIMDLane lane { SIMDLane::v128 };
    SIMDSignMode signMode { SIMDSignMode::None };
    uint8_t valid { 0 };
};

static constexpr size_t wasmSimdOpTableSize = 0x114;

static constexpr std::array<WasmSimdOpDesc, wasmSimdOpTableSize> makeWasmSimdOpTable()
{
    std::array<WasmSimdOpDesc, wasmSimdOpTableSize> table { };
#define FILL_SIMD_GENERAL(name, opcode, laneOp, laneVal, signVal) \
    table[opcode] = WasmSimdOpDesc { SIMDLaneOperation::laneOp, laneVal, signVal, 1 };
    FOR_EACH_WASM_EXT_SIMD_GENERAL_OP(FILL_SIMD_GENERAL)
#undef FILL_SIMD_GENERAL
#define FILL_SIMD_REL(name, opcode, laneOp, laneVal, signVal, relArg) \
    table[opcode] = WasmSimdOpDesc { SIMDLaneOperation::laneOp, laneVal, signVal, 1 };
    FOR_EACH_WASM_EXT_SIMD_REL_OP(FILL_SIMD_REL)
#undef FILL_SIMD_REL
    return table;
}

static constexpr auto wasmSimdOpTable = makeWasmSimdOpTable();

static ALWAYS_INLINE B3::Air::Arg wasmSimdRelArg(SIMDLaneOperation op, SIMDLane lane, SIMDSignMode signMode)
{
    if (lane == SIMDLane::f32x4 || lane == SIMDLane::f64x2) {
        switch (op) {
        case SIMDLaneOperation::Equal:
            return B3::Air::Arg::doubleCond(MacroAssembler::DoubleEqualAndOrdered);
        case SIMDLaneOperation::NotEqual:
            return B3::Air::Arg::doubleCond(MacroAssembler::DoubleNotEqualOrUnordered);
        case SIMDLaneOperation::LessThan:
            return B3::Air::Arg::doubleCond(MacroAssembler::DoubleLessThanAndOrdered);
        case SIMDLaneOperation::GreaterThan:
            return B3::Air::Arg::doubleCond(MacroAssembler::DoubleGreaterThanAndOrdered);
        case SIMDLaneOperation::LessThanOrEqual:
            return B3::Air::Arg::doubleCond(MacroAssembler::DoubleLessThanOrEqualAndOrdered);
        case SIMDLaneOperation::GreaterThanOrEqual:
            return B3::Air::Arg::doubleCond(MacroAssembler::DoubleGreaterThanOrEqualAndOrdered);
        default:
            RELEASE_ASSERT_NOT_REACHED();
        }
    }
    bool isUnsigned = signMode == SIMDSignMode::Unsigned && lane != SIMDLane::i64x2;
    switch (op) {
    case SIMDLaneOperation::Equal:
        return B3::Air::Arg::relCond(MacroAssembler::Equal);
    case SIMDLaneOperation::NotEqual:
        return B3::Air::Arg::relCond(MacroAssembler::NotEqual);
    case SIMDLaneOperation::LessThan:
        return B3::Air::Arg::relCond(isUnsigned ? MacroAssembler::Below : MacroAssembler::LessThan);
    case SIMDLaneOperation::GreaterThan:
        return B3::Air::Arg::relCond(isUnsigned ? MacroAssembler::Above : MacroAssembler::GreaterThan);
    case SIMDLaneOperation::LessThanOrEqual:
        return B3::Air::Arg::relCond(isUnsigned ? MacroAssembler::BelowOrEqual : MacroAssembler::LessThanOrEqual);
    case SIMDLaneOperation::GreaterThanOrEqual:
        return B3::Air::Arg::relCond(isUnsigned ? MacroAssembler::AboveOrEqual : MacroAssembler::GreaterThanOrEqual);
    default:
        RELEASE_ASSERT_NOT_REACHED();
    }
}
#endif

enum class BlockType {
    If,
    Else,
    Block,
    Loop,
    TopLevel,
    Try,
    TryTable,
    Catch,
};

enum class CatchKind {
    Catch = 0x00,
    CatchRef = 0x01,
    CatchAll = 0x02,
    CatchAllRef = 0x03,
};
OVERLOAD_RELATIONAL_OPERATORS_FOR_ENUM_CLASS_WITH_INTEGRALS(CatchKind);

struct ControlRef {
    size_t m_index { 0 };
};

template<typename Control, typename Expression, typename Call>
struct FunctionParserTypes {
    using ControlType = Control;
    using ExpressionType = Expression;
    using CallType = Call;

    class TypedExpression {
    public:
        TypedExpression()
            : m_type(Types::Void)
        {
        }

        TypedExpression(Type type, ExpressionType value)
            : m_type(type)
            , m_value(value)
        {
        }

        Type type() const { return m_type; }
        void setType(Type type) { m_type = type; }

        ExpressionType& value() LIFETIME_BOUND { return m_value; }
        ExpressionType value() const { return m_value; }
        operator ExpressionType() const { return m_value; }

        ExpressionType operator->() const { return m_value; }

        void dump(PrintStream& out) const
        {
            out.print(m_value, ": "_s, m_type);
        }

    private:
        Type m_type;
        ExpressionType m_value;
    };
    using Stack = Vector<TypedExpression, 16, UnsafeVectorOverflow>;

    struct ControlEntry {
        // FIXME: This field is dead on every ControlEntry that isn't an `if` with
        // args. On JetStream3, 100% of `if` blocks had argumentCount==0 and 86%
        // never reached an `else`, so 100% of these slots store an empty
        // FixedVector. Consider moving this to a sparse side data structure keyed
        // by the few `if`s that actually have args. Alternatively, since control
        // is structured there could be another parser-wide expression stack for
        // else blocks.
        FixedVector<TypedExpression> elseBlockStack;
        // Offset in the parser's single contiguous expression-stack Vector where
        // this entry's own slice begins (its args followed by values pushed by
        // its body). While this entry is the innermost, equals m_currentStackBegin.
        uint32_t enclosedStackBegin;
        ControlType controlData;
    };
    using ControlStack = Vector<ControlEntry, 16>;

    using ResultList = Vector<ExpressionType, 8>;

    using ArgumentList = Vector<TypedExpression, 8>;

    struct CatchHandler {
        CatchKind type;
        uint32_t tag;
        const RTT* exceptionSignature;
        ControlRef target;
    };
};

template<typename Context>
class FunctionParser : public FunctionParserTypes<typename Context::ControlType, typename Context::ExpressionType, typename Context::CallType> {
    WTF_MAKE_TZONE_ALLOCATED_TEMPLATE(FunctionParser);
public:
    typedef String ErrorType;
    typedef std::unexpected<ErrorType> UnexpectedResult;
    typedef std::expected<void, ErrorType> PartialResult;
    typedef std::expected<void, ErrorType> Result;

    std::span<const uint8_t> source() const { return m_source; }
    size_t offset() const { return m_offset; }

    using CallType = typename FunctionParser::CallType;
    using ControlType = typename FunctionParser::ControlType;
    using ControlEntry = typename FunctionParser::ControlEntry;
    using ControlStack = typename FunctionParser::ControlStack;
    using ExpressionType = typename FunctionParser::ExpressionType;
    using TypedExpression = typename FunctionParser::TypedExpression;
    using Stack = typename FunctionParser::Stack;
    using ResultList = typename FunctionParser::ResultList;
    using ArgumentList = typename FunctionParser::ArgumentList;
    using CatchHandler = typename FunctionParser::CatchHandler;

    FunctionParser(Context&, std::span<const uint8_t> function, BlockSignature, const ModuleInformation&);
    FunctionParser(Context& context, std::span<const uint8_t> function, const RTT& signature, const ModuleInformation& info)
        : FunctionParser(context, function, BlockSignature { signature }, info)
    {
    }

    [[nodiscard]] Result parse();

    OpType currentOpcode() const { return m_currentOpcode; }
    uint32_t currentExtendedOpcode() const { return m_currentExtOp; }
    size_t currentOpcodeStartingOffset() const { return m_currentOpcodeStartingOffset; }
    const RTT& signatureRTT() const { return m_signature.rtt(); }
    const Type& typeOfLocal(uint32_t localIndex) const { return m_locals[localIndex]; }
    bool unreachableBlocks() const { return m_unreachableBlocks; }

    ControlStack& controlStack() LIFETIME_BOUND { return m_controlStack; }

    // Returns the slice of the single backing Vector belonging to the
    // currently-active control block.
    std::span<TypedExpression> expressionStack() LIFETIME_BOUND
    {
        return m_expressionStack.mutableSpan().subspan(m_currentStackBegin);
    }
    std::span<const TypedExpression> expressionStack() const LIFETIME_BOUND
    {
        return m_expressionStack.span().subspan(m_currentStackBegin);
    }

    // Slice of m_expressionStack belonging to the parent of the entry at controlIndex:
    // the values live in that parent at the moment this entry was opened, after its
    // args were taken out. For the outermost (TopLevel) entry, this slice is empty.
    std::span<const TypedExpression> enclosedSliceOf(size_t controlIndex) const LIFETIME_BOUND
    {
        ASSERT(controlIndex < m_controlStack.size());
        uint32_t begin = controlIndex ? m_controlStack[controlIndex - 1].enclosedStackBegin : 0;
        uint32_t end = m_controlStack[controlIndex].enclosedStackBegin;
        return m_expressionStack.span().subspan(begin, end - begin);
    }
    std::span<TypedExpression> enclosedSliceOf(size_t controlIndex) LIFETIME_BOUND
    {
        ASSERT(controlIndex < m_controlStack.size());
        uint32_t begin = controlIndex ? m_controlStack[controlIndex - 1].enclosedStackBegin : 0;
        uint32_t end = m_controlStack[controlIndex].enclosedStackBegin;
        return m_expressionStack.mutableSpan().subspan(begin, end - begin);
    }

    ControlEntry& resolveControlRef(ControlRef ref) { return m_controlStack[ref.m_index]; }

    uint32_t getStackHeightInValues() const
    {
        return m_expressionStack.size();
    }

    uint32_t getControlEntryStackHeightInValues() const
    {
        return m_currentStackBegin;
    }

    uint32_t numCallProfiles() const { return m_callProfileIndex; }

private:
    static constexpr bool verbose = false;

    // After takeLast() on m_controlStack, the new parent's enclosedStackBegin
    // is where the just-ended block's enclosed slice ends (or 0 at TopLevel).
    uint32_t parentEntryBegin() const
    {
        return m_controlStack.isEmpty() ? 0 : m_controlStack.last().enclosedStackBegin;
    }

    TypedExpression replayPop(ASCIILiteral tag)
    {
        TypedExpression value = m_expressionStack.takeLast();
        m_context.didPopValueFromStack(value, tag);
        return value;
    }

    ArgumentList replayPopArgs(size_t count, ASCIILiteral tag)
    {
        ArgumentList args(count);
        size_t first = m_expressionStack.size() - count;
        for (size_t i = 0; i < count; ++i) {
            TypedExpression arg = m_expressionStack[m_expressionStack.size() - i - 1];
            args[count - i - 1] = arg;
            m_context.didPopValueFromStack(arg, tag);
        }
        m_expressionStack.shrink(first);
        return args;
    }

    static bool replayBatchThunk(void*, WasmFunctionSinkState&, std::span<const WasmParsedEvent>, std::span<const uint32_t>);
    [[nodiscard]] PartialResult replayBatch(WasmFunctionSinkState&, std::span<const WasmParsedEvent>, std::span<const uint32_t>);
    [[nodiscard]] PartialResult replaySIMDOrAtomicEvent(const WasmParsedEvent&);
    [[nodiscard]] PartialResult replayGCEvent(const WasmParsedEvent&);

#define WASM_TRY_ADD_TO_CONTEXT(add_expression) WASM_FAIL_IF_HELPER_FAILS(m_context.add_expression)

    Context& m_context;
    Stack m_expressionStack;
    // Backing offset where the currently-active control block's slice begins
    // in m_expressionStack. Every active block's live values share that one
    // Vector; m_expressionStack[m_currentStackBegin..end] is the live block.
    uint32_t m_currentStackBegin { 0 };
    ControlStack m_controlStack;
    Vector<Type, 16> m_locals;
    const BlockSignature m_signature;
    const ModuleInformation& m_info;

    OpType m_currentOpcode { 0 };
    uint32_t m_currentExtOp { 0 };
    size_t m_currentOpcodeStartingOffset { 0 };

    unsigned m_unreachableBlocks { 0 };
    unsigned m_loopIndex { 0 };
    unsigned m_callProfileIndex { 0 };
    String m_replayError;

protected:
    size_t m_offset = 0;

    template<typename... Args>
    [[nodiscard]] NEVER_INLINE UnexpectedResult fail(Args... args) const
    {
        return UnexpectedResult(makeString("WebAssembly.Module doesn't parse at byte "_s, m_offset, ": "_s, args...));
    }

private:
    std::span<const uint8_t> m_source;
};

WTF_MAKE_TZONE_ALLOCATED_TEMPLATE_IMPL(template<typename Context>, FunctionParser<Context>);

template<typename Context>
FunctionParser<Context>::FunctionParser(Context& context, std::span<const uint8_t> function, BlockSignature signature, const ModuleInformation& info)
    : m_context(context)
    , m_signature(signature)
    , m_info(info)
    , m_source(function)
{
    if (verbose)
        dataLogLn("Parsing function starting at: ", (uintptr_t)function.data(), " of length: ", function.size(), " with signature: ", signature);
    m_context.setParser(this);
}


ALWAYS_INLINE WasmFunctionContextInfo makeWasmFunctionContextInfo(const ModuleInformation& info, const BlockSignature& signature, uint32_t contextFlags)
{
    uint32_t flags = contextFlags;
    if (Options::useWasmSIMD())
        flags |= WasmFunctionContextFlagUseWasmSIMD;
    if (Options::useWasmRelaxedSIMD())
        flags |= WasmFunctionContextFlagUseWasmRelaxedSIMD;
    if (Options::useWasmTailCalls())
        flags |= WasmFunctionContextFlagUseWasmTailCalls;
    if (Options::useWasmWideArithmetic())
        flags |= WasmFunctionContextFlagUseWasmWideArithmetic;
#if ENABLE(WEBASSEMBLY_OMGJIT)
    if (Options::dumpWasmOpcodeStatistics())
        flags |= WasmFunctionContextFlagDumpOpcodeStatistics;
#endif
    if (ASSERT_ENABLED && Options::crashOnFailedWasmValidate())
        flags |= WasmFunctionContextFlagCrashOnFailedValidate;
#if ENABLE(B3_JIT)
    flags |= WasmFunctionContextFlagHasB3JIT;
#endif
    if (info.memoryCount() > 0 && info.memories[0].isMemory64())
        flags |= WasmFunctionContextFlagMemory0Is64;
    uint32_t sigArgCount = 0;
    uint32_t sigRetCount = 0;
    if (signature.holdsRTT() && signature.rtt().kind() == RTTKind::Function) {
        const auto& rtt = signature.rtt();
        flags |= WasmFunctionContextFlagSigIsFunction;
        if (rtt.argumentsOrResultsIncludeV128())
            flags |= WasmFunctionContextFlagSigHasV128;
        if (rtt.hasReturnedV128())
            flags |= WasmFunctionContextFlagSigHasReturnedV128;
        sigArgCount = rtt.argumentCount();
        sigRetCount = rtt.returnCount();
    }
    return WasmFunctionContextInfo {
        flags,
        static_cast<uint32_t>(info.typeCount()),
        static_cast<uint32_t>(info.tableCount()),
        static_cast<uint32_t>(info.memoryCount()),
        static_cast<uint32_t>(info.globals.size()),
        static_cast<uint32_t>(info.functionIndexSpaceSize()),
        static_cast<uint32_t>(info.exceptionIndexSpaceSize()),
        static_cast<uint32_t>(info.elementCount()),
        static_cast<uint32_t>(info.dataSegmentsCount()),
        maxFunctionLocals,
        maxArrayNewFixedArgs,
        sigArgCount,
        sigRetCount,
    };
}

// Entry points and single-template batched replay method on FunctionParser<Context>.
// Included inside WasmFunctionParser.h after the FunctionParser<Context> class definition.
template<typename Context>
auto FunctionParser<Context>::parse() -> Result
{
    uint32_t contextFlags = 0;
    if constexpr (Context::shouldFuseBranchCompare)
        contextFlags |= WasmFunctionContextFlagShouldFuseBranchCompare;
    if constexpr (Context::validateFunctionBodySize)
        contextFlags |= WasmFunctionContextFlagValidateFunctionBodySize;

    WasmFunctionContextInfo contextInfo = makeWasmFunctionContextInfo(m_info, m_signature, contextFlags);
    WasmFunctionSinkState sink(m_info, m_signature, this, &FunctionParser<Context>::replayBatchThunk);
    bool ok = parseWasmFunctionBodyWithSwift(source(), contextInfo, static_cast<WasmFunctionSinkFacade&>(sink));
    if (!ok || sink.failed()) [[unlikely]] {
        if (!m_replayError.isNull())
            return makeUnexpected(WTF::move(m_replayError));
        return makeUnexpected(sink.takeSwiftError());
    }
    RELEASE_ASSERT(!sink.failed() && m_controlStack.isEmpty());
    return { };
}

template<typename Context>
bool FunctionParser<Context>::replayBatchThunk(void* rawParser, WasmFunctionSinkState& sink, std::span<const WasmParsedEvent> events, std::span<const uint32_t> auxU32)
{
    auto& self = *static_cast<FunctionParser<Context>*>(rawParser);
    auto result = self.replayBatch(sink, events, auxU32);
    if (!result) [[unlikely]] {
        self.m_replayError = WTF::move(result.error());
        return false;
    }
    return true;
}

template<typename Context>
auto FunctionParser<Context>::replayBatch(WasmFunctionSinkState& sink, std::span<const WasmParsedEvent> events, std::span<const uint32_t> auxU32) -> PartialResult
{
    auto pop = [&](ASCIILiteral tag) {
        return replayPop(tag);
    };
    auto popArgs = [&](size_t count, ASCIILiteral tag) {
        return replayPopArgs(count, tag);
    };
    auto controlAtDepth = [&](uint32_t depth) -> ControlType& {
        return m_controlStack[m_controlStack.size() - 1 - depth].controlData;
    };
    auto widenArgs = [&](const BlockSignature& sig) {
        uint32_t count = sig.argumentCount();
        uint32_t base = m_expressionStack.size() - count;
        for (uint32_t i = 0; i < count; ++i)
            m_expressionStack[base + i].setType(sig.argumentType(i));
    };
    auto widenResults = [&](const BlockSignature& sig) {
        for (uint32_t i = 0; i < sig.returnCount(); ++i)
            m_expressionStack[m_currentStackBegin + i].setType(sig.returnType(i));
    };
    auto widenCondBranch = [&](const ControlType& target) {
        uint32_t arity = target.branchTargetArity();
        uint32_t base = m_expressionStack.size() - arity;
        for (uint32_t i = 0; i < arity; ++i)
            m_expressionStack[base + i].setType(target.branchTargetType(i));
    };
    auto pushCallResults = [&](const RTT& sig, const ResultList& results) {
        for (unsigned i = 0; i < sig.returnCount(); ++i)
            m_expressionStack.constructAndAppend(sig.returnType(i), results[i]);
    };
    auto pushControl = [&](ControlType&& control, uint32_t argCount, bool saveElse) {
        uint32_t newBegin = m_expressionStack.size() - argCount;
        FixedVector<TypedExpression> elseSave;
        if (saveElse && argCount) {
            elseSave = FixedVector<TypedExpression>::createWithSizeFromGenerator(argCount, [&](size_t i) {
                return m_expressionStack[newBegin + i];
            });
        }
        m_controlStack.constructAndAppend(WTF::move(elseSave), newBegin, WTF::move(control));
        m_currentStackBegin = newBegin;
    };

    for (const auto& event : events) {
        WasmEventKind eventKind = static_cast<WasmEventKind>(event.kind);
        if (event.flags & WasmEventFlagCallWill) {
            uint32_t startOffset = static_cast<uint32_t>(event.imm2 >> 32);
            uint32_t endOffset = static_cast<uint32_t>(event.imm2 & 0xFFFFFFFFu);
            m_currentOpcodeStartingOffset = startOffset;
            m_offset = startOffset + 1;
            m_currentOpcode = static_cast<OpType>(event.flags & WasmEventFlagOpcodeMask);
            m_context.willParseOpcode();
            if (event.flags & WasmEventFlagCallWillExt) {
                m_currentExtOp = event.imm0;
                m_context.willParseExtendedOpcode();
            }
            m_offset = endOffset;
        }

        switch (eventKind) {
        case WasmEventKind::NotifyUsesSIMD:
            m_context.notifyFunctionUsesSIMD();
            break;
        case WasmEventKind::AddArguments: {
            const auto& sig = m_signature.rtt();
            WASM_ALLOCATOR_FAIL_IF(!m_context.addArguments(sig), "can't add "_s, sig.argumentCount(), " arguments to Function"_s);
            WASM_ALLOCATOR_FAIL_IF(!m_locals.tryReserveCapacity(sig.argumentCount()), "can't allocate enough memory for function's "_s, sig.argumentCount(), " arguments"_s);
            m_locals.appendUsingFunctor(sig.argumentCount(), [&](size_t i) {
                return sig.argumentType(i);
            });
            break;
        }
        case WasmEventKind::AddLocal: {
            Type localType = sink.unpackValidatedTypeFromU64(event.imm1);
            WASM_ALLOCATOR_FAIL_IF(!m_locals.tryReserveCapacity(m_locals.size() + event.imm0), "can't allocate enough memory for function's "_s, m_locals.size() + event.imm0, " locals"_s);
            m_locals.appendUsingFunctor(event.imm0, [&](size_t) {
                return localType;
            });
            WASM_TRY_ADD_TO_CONTEXT(addLocal(localType, event.imm0));
            break;
        }
        case WasmEventKind::DidFinishParsingLocals:
            m_offset = static_cast<uint32_t>(event.imm2 & 0xFFFFFFFFu);
            m_context.didFinishParsingLocals();
            break;
        case WasmEventKind::AddTopLevel:
            m_controlStack.constructAndAppend(FixedVector<TypedExpression> { }, 0u, m_context.addTopLevel(BlockSignature { m_signature }));
            break;
        case WasmEventKind::EndTopLevel:
            m_offset = static_cast<uint32_t>(event.imm2 & 0xFFFFFFFFu);
            WASM_FAIL_IF_HELPER_FAILS(m_context.endTopLevel(m_expressionStack.span()));
            break;

        case WasmEventKind::UnaryOp: {
            TypedExpression value = pop("unary"_s);
            ExpressionType result;
            switch (static_cast<OpType>(event.flags & WasmEventFlagOpcodeMask)) {
#define CREATE_CASE(name, id, b3op, inc, operandType, returnType) \
            case OpType::name: \
                WASM_TRY_ADD_TO_CONTEXT(add##name(value, result)); \
                m_expressionStack.constructAndAppend(Types::returnType, result); \
                break;
                FOR_EACH_WASM_UNARY_OP(CREATE_CASE)
#undef CREATE_CASE
            default:
                RELEASE_ASSERT_NOT_REACHED();
            }
            break;
        }
        case WasmEventKind::BinaryOp: {
            TypedExpression right = pop("binary right"_s);
            TypedExpression left = pop("binary left"_s);
            ExpressionType result;
            switch (static_cast<OpType>(event.flags & WasmEventFlagOpcodeMask)) {
#define CREATE_CASE(name, id, b3op, inc, lhsType, rhsType, returnType) \
            case OpType::name: \
                WASM_TRY_ADD_TO_CONTEXT(add##name(left, right, result)); \
                m_expressionStack.constructAndAppend(Types::returnType, result); \
                break;
                FOR_EACH_WASM_BINARY_OP(CREATE_CASE)
#undef CREATE_CASE
            default:
                RELEASE_ASSERT_NOT_REACHED();
            }
            break;
        }
        case WasmEventKind::FusedUnaryBranchCompare:
        case WasmEventKind::FusedUnaryIfCompare: {
            if constexpr (!Context::shouldFuseBranchCompare)
                RELEASE_ASSERT_NOT_REACHED();
            OpType compareOp = static_cast<OpType>(event.flags & WasmEventFlagOpcodeMask);
            TypedExpression value = pop("unary"_s);
            if (event.kind == static_cast<uint16_t>(WasmEventKind::FusedUnaryBranchCompare)) {
                ControlType& data = controlAtDepth(event.imm0);
                widenCondBranch(data);
                WASM_TRY_ADD_TO_CONTEXT(addFusedBranchCompare(compareOp, data, value, expressionStack()));
            } else {
                BlockSignature sig = sink.unpackValidatedBlockSig(event.imm0, event.imm1);
                uint32_t argCount = sig.argumentCount();
                widenArgs(sig);
                ControlType control;
                WASM_TRY_ADD_TO_CONTEXT(addFusedIfCompare(compareOp, value, WTF::move(sig), m_expressionStack.mutableSpan().last(argCount), control));
                pushControl(WTF::move(control), argCount, true);
            }
            break;
        }
        case WasmEventKind::FusedBinaryBranchCompare:
        case WasmEventKind::FusedBinaryIfCompare: {
            if constexpr (!Context::shouldFuseBranchCompare)
                RELEASE_ASSERT_NOT_REACHED();
            TypedExpression right = pop("binary right"_s);
            TypedExpression left = pop("binary left"_s);
            OpType compareOp = static_cast<OpType>(event.flags & WasmEventFlagOpcodeMask);
            bool isIf = event.kind == static_cast<uint16_t>(WasmEventKind::FusedBinaryIfCompare);
            m_currentOpcodeStartingOffset = static_cast<uint32_t>(isIf ? event.imm3 : event.imm1);
            m_currentOpcode = isIf ? OpType::If : OpType::BrIf;
            m_context.willParseOpcode();
            if (!isIf) {
                ControlType& data = controlAtDepth(event.imm0);
                widenCondBranch(data);
                WASM_TRY_ADD_TO_CONTEXT(addFusedBranchCompare(compareOp, data, left, right, expressionStack()));
            } else {
                BlockSignature sig = sink.unpackValidatedBlockSig(event.imm0, event.imm1);
                uint32_t argCount = sig.argumentCount();
                widenArgs(sig);
                ControlType control;
                WASM_TRY_ADD_TO_CONTEXT(addFusedIfCompare(compareOp, left, right, WTF::move(sig), m_expressionStack.mutableSpan().last(argCount), control));
                pushControl(WTF::move(control), argCount, true);
            }
            m_context.didParseOpcode();
            break;
        }
        case WasmEventKind::Const: {
            OpType constOp = static_cast<OpType>(event.flags & WasmEventFlagOpcodeMask);
            if (constOp == I32Const)
                m_expressionStack.constructAndAppend(Types::I32, m_context.addConstant(Types::I32, static_cast<int32_t>(event.imm1)));
            else if (constOp == I64Const)
                m_expressionStack.constructAndAppend(Types::I64, m_context.addConstant(Types::I64, static_cast<int64_t>(event.imm1)));
            else if (constOp == F32Const)
                m_expressionStack.constructAndAppend(Types::F32, m_context.addConstant(Types::F32, static_cast<uint32_t>(event.imm1)));
            else
                m_expressionStack.constructAndAppend(Types::F64, m_context.addConstant(Types::F64, event.imm1));
            break;
        }
        case WasmEventKind::Select:
        case WasmEventKind::AnnotatedSelect: {
            TypedExpression condition = pop("select condition"_s);
            TypedExpression zero = pop("select zero"_s);
            TypedExpression nonZero = pop("select non-zero"_s);
            Type resultType = event.kind == static_cast<uint16_t>(WasmEventKind::AnnotatedSelect)
                ? sink.unpackValidatedTypeFromU64(event.imm1)
                : zero.type();
            ExpressionType result;
            WASM_TRY_ADD_TO_CONTEXT(addSelect(condition, nonZero, zero, result));
            m_expressionStack.constructAndAppend(resultType, result);
            break;
        }
        case WasmEventKind::Drop: {
            TypedExpression last = pop("can't drop on empty stack"_s);
            WASM_TRY_ADD_TO_CONTEXT(addDrop(last));
            break;
        }
        case WasmEventKind::Nop:
            break;

        case WasmEventKind::GetLocal: {
            ExpressionType result;
            WASM_TRY_ADD_TO_CONTEXT(getLocal(event.imm0, result));
            m_expressionStack.constructAndAppend(m_locals[event.imm0], result);
            break;
        }
        case WasmEventKind::SetLocal: {
            TypedExpression value = pop("set_local"_s);
            WASM_TRY_ADD_TO_CONTEXT(setLocal(event.imm0, value));
            break;
        }
        case WasmEventKind::TeeLocal: {
            TypedExpression value = pop("tee_local"_s);
            ExpressionType result;
            WASM_TRY_ADD_TO_CONTEXT(teeLocal(event.imm0, value, result));
            m_expressionStack.constructAndAppend(m_locals[event.imm0], result);
            break;
        }
        case WasmEventKind::GetGlobal: {
            ExpressionType result;
            WASM_TRY_ADD_TO_CONTEXT(getGlobal(event.imm0, result));
            m_expressionStack.constructAndAppend(m_info.globals[event.imm0].type, result);
            break;
        }
        case WasmEventKind::SetGlobal: {
            TypedExpression value = pop("set_global value"_s);
            WASM_TRY_ADD_TO_CONTEXT(setGlobal(event.imm0, value));
            break;
        }

        case WasmEventKind::Load: {
            uint8_t memIdx = static_cast<uint8_t>(event.imm0);
            TypedExpression pointer = pop("load pointer"_s);
            ExpressionType result;
            LoadOpType loadOp = static_cast<LoadOpType>(event.flags & WasmEventFlagOpcodeMask);
            switch (static_cast<OpType>(loadOp)) {
#define CREATE_CASE(name, id, b3op, inc, memoryType) \
            case OpType::name: \
                WASM_TRY_ADD_TO_CONTEXT(load(loadOp, pointer, result, event.imm1, memIdx)); \
                m_expressionStack.constructAndAppend(Types::memoryType, result); \
                break;
                FOR_EACH_WASM_MEMORY_LOAD_OP(CREATE_CASE)
#undef CREATE_CASE
            default:
                RELEASE_ASSERT_NOT_REACHED();
            }
            break;
        }
        case WasmEventKind::Store: {
            uint8_t memIdx = static_cast<uint8_t>(event.imm0);
            TypedExpression value = pop("store value"_s);
            TypedExpression pointer = pop("store pointer"_s);
            StoreOpType storeOp = static_cast<StoreOpType>(event.flags & WasmEventFlagOpcodeMask);
            WASM_TRY_ADD_TO_CONTEXT(store(storeOp, pointer, value, event.imm1, memIdx));
            break;
        }
        case WasmEventKind::GrowMemory: {
            uint8_t memIdx = static_cast<uint8_t>(event.imm0);
            TypedExpression delta = pop("grow_memory"_s);
            ExpressionType result;
            WASM_TRY_ADD_TO_CONTEXT(addGrowMemory(delta, result, memIdx));
            m_expressionStack.constructAndAppend(m_info.memory(memIdx).isMemory64() ? Types::I64 : Types::I32, result);
            break;
        }
        case WasmEventKind::CurrentMemory: {
            ExpressionType result;
            uint8_t memIdx = static_cast<uint8_t>(event.imm0);
            WASM_TRY_ADD_TO_CONTEXT(addCurrentMemory(result, memIdx));
            m_expressionStack.constructAndAppend(m_info.memory(memIdx).isMemory64() ? Types::I64 : Types::I32, result);
            break;
        }
        case WasmEventKind::MemoryFill: {
            uint8_t memIdx = static_cast<uint8_t>(event.imm1);
            TypedExpression count = pop("memory.fill"_s);
            TypedExpression targetValue = pop("memory.fill"_s);
            TypedExpression dstAddress = pop("memory.fill"_s);
            WASM_TRY_ADD_TO_CONTEXT(addMemoryFill(dstAddress, targetValue, count, memIdx));
            break;
        }
        case WasmEventKind::MemoryCopy: {
            uint8_t dstMem = static_cast<uint8_t>(event.imm1 >> 8);
            uint8_t srcMem = static_cast<uint8_t>(event.imm1 & 0xFFu);
            TypedExpression count = pop("memory.copy"_s);
            TypedExpression srcAddress = pop("memory.copy"_s);
            TypedExpression dstAddress = pop("memory.copy"_s);
            WASM_TRY_ADD_TO_CONTEXT(addMemoryCopy(dstAddress, srcAddress, count, dstMem, srcMem));
            break;
        }
        case WasmEventKind::MemoryInit: {
            uint32_t dataIdx = static_cast<uint32_t>(event.imm1 >> 32);
            uint8_t memIdx = static_cast<uint8_t>(event.imm1 & 0xFFu);
            TypedExpression length = pop("memory.init"_s);
            TypedExpression srcAddress = pop("memory.init"_s);
            TypedExpression dstAddress = pop("memory.init"_s);
            WASM_TRY_ADD_TO_CONTEXT(addMemoryInit(dataIdx, dstAddress, srcAddress, length, memIdx));
            break;
        }
        case WasmEventKind::DataDrop:
            WASM_TRY_ADD_TO_CONTEXT(addDataDrop(static_cast<uint32_t>(event.imm1)));
            break;
        case WasmEventKind::TruncSaturated: {
            TypedExpression value = pop("unary"_s);
            ExpressionType result;
            switch (static_cast<Ext1OpType>(event.imm0)) {
#define CREATE_CASE(name, id, b3op, inc, operandType, returnType) \
            case Ext1OpType::name: \
                WASM_TRY_ADD_TO_CONTEXT(truncSaturated(Ext1OpType::name, value, result, Types::returnType, Types::operandType)); \
                m_expressionStack.constructAndAppend(Types::returnType, result); \
                break;
                FOR_EACH_WASM_TRUNC_SATURATED_OP(CREATE_CASE)
#undef CREATE_CASE
            default:
                RELEASE_ASSERT_NOT_REACHED();
            }
            break;
        }
        case WasmEventKind::WideArithmetic: {
            Ext1OpType extOp = static_cast<Ext1OpType>(event.imm0);
            ExpressionType resultLo, resultHi;
            if (extOp == Ext1OpType::I64Add128 || extOp == Ext1OpType::I64Sub128) {
                TypedExpression rhsHi = pop("i64.add128/sub128"_s);
                TypedExpression rhsLo = pop("i64.add128/sub128"_s);
                TypedExpression lhsHi = pop("i64.add128/sub128"_s);
                TypedExpression lhsLo = pop("i64.add128/sub128"_s);
                if (extOp == Ext1OpType::I64Add128)
                    WASM_TRY_ADD_TO_CONTEXT(addI64Add128(lhsLo, lhsHi, rhsLo, rhsHi, resultLo, resultHi));
                else
                    WASM_TRY_ADD_TO_CONTEXT(addI64Sub128(lhsLo, lhsHi, rhsLo, rhsHi, resultLo, resultHi));
            } else {
                TypedExpression rhs = pop("i64.mul_wide"_s);
                TypedExpression lhs = pop("i64.mul_wide"_s);
                if (extOp == Ext1OpType::I64MulWideS)
                    WASM_TRY_ADD_TO_CONTEXT(addI64MulWideS(lhs, rhs, resultLo, resultHi));
                else
                    WASM_TRY_ADD_TO_CONTEXT(addI64MulWideU(lhs, rhs, resultLo, resultHi));
            }
            m_expressionStack.constructAndAppend(Types::I64, resultLo);
            m_expressionStack.constructAndAppend(Types::I64, resultHi);
            break;
        }

        case WasmEventKind::TableGet: {
            TypedExpression index = pop("table.get"_s);
            ExpressionType result;
            WASM_TRY_ADD_TO_CONTEXT(addTableGet(event.imm0, index, result));
            m_expressionStack.constructAndAppend(m_info.table(event.imm0).wasmType(), result);
            break;
        }
        case WasmEventKind::TableSet: {
            TypedExpression value = pop("table.set"_s);
            TypedExpression index = pop("table.set"_s);
            WASM_TRY_ADD_TO_CONTEXT(addTableSet(event.imm0, index, value));
            break;
        }
        case WasmEventKind::TableInit: {
            uint32_t elemIdx = static_cast<uint32_t>(event.imm1 >> 32);
            uint32_t tableIdx = static_cast<uint32_t>(event.imm1);
            TypedExpression length = pop("table.init"_s);
            TypedExpression srcOffset = pop("table.init"_s);
            TypedExpression dstOffset = pop("table.init"_s);
            WASM_TRY_ADD_TO_CONTEXT(addTableInit(elemIdx, tableIdx, dstOffset, srcOffset, length));
            break;
        }
        case WasmEventKind::ElemDrop:
            WASM_TRY_ADD_TO_CONTEXT(addElemDrop(static_cast<uint32_t>(event.imm1)));
            break;
        case WasmEventKind::TableSize: {
            uint32_t tableIdx = static_cast<uint32_t>(event.imm1);
            ExpressionType result;
            WASM_TRY_ADD_TO_CONTEXT(addTableSize(tableIdx, result));
            m_expressionStack.constructAndAppend(m_info.table(tableIdx).addressType().asWasmType(), result);
            break;
        }
        case WasmEventKind::TableGrow: {
            uint32_t tableIdx = static_cast<uint32_t>(event.imm1);
            TypedExpression delta = pop("table.grow"_s);
            TypedExpression fill = pop("table.grow"_s);
            ExpressionType result;
            WASM_TRY_ADD_TO_CONTEXT(addTableGrow(tableIdx, fill, delta, result));
            m_expressionStack.constructAndAppend(m_info.table(tableIdx).addressType().asWasmType(), result);
            break;
        }
        case WasmEventKind::TableFill: {
            uint32_t tableIdx = static_cast<uint32_t>(event.imm1);
            TypedExpression count = pop("table.fill"_s);
            TypedExpression fill = pop("table.fill"_s);
            TypedExpression offset = pop("table.fill"_s);
            WASM_TRY_ADD_TO_CONTEXT(addTableFill(tableIdx, offset, fill, count));
            break;
        }
        case WasmEventKind::TableCopy: {
            uint32_t dstIdx = static_cast<uint32_t>(event.imm1 >> 32);
            uint32_t srcIdx = static_cast<uint32_t>(event.imm1);
            TypedExpression length = pop("table.copy"_s);
            TypedExpression srcOffset = pop("table.copy"_s);
            TypedExpression dstOffset = pop("table.copy"_s);
            WASM_TRY_ADD_TO_CONTEXT(addTableCopy(dstIdx, srcIdx, dstOffset, srcOffset, length));
            break;
        }

        case WasmEventKind::RefNull: {
            Type nullType = sink.unpackValidatedTypeFromU64(event.imm1);
            m_expressionStack.constructAndAppend(nullType, m_context.addConstant(nullType, JSValue::encode(jsNull())));
            break;
        }
        case WasmEventKind::RefIsNull: {
            TypedExpression value = pop("ref.is_null"_s);
            ExpressionType result;
            WASM_TRY_ADD_TO_CONTEXT(addRefIsNull(value, result));
            m_expressionStack.constructAndAppend(Types::I32, result);
            break;
        }
        case WasmEventKind::RefFunc: {
            FunctionSpaceIndex fnIdx(event.imm0);
            ExpressionType result;
            WASM_TRY_ADD_TO_CONTEXT(addRefFunc(fnIdx, result));
            m_expressionStack.constructAndAppend(Type { TypeKind::Ref, m_info.rtt(fnIdx).asTypeIndex() }, result);
            break;
        }
        case WasmEventKind::RefAsNonNull: {
            TypedExpression ref = pop("ref.as_non_null"_s);
            ExpressionType result;
            WASM_TRY_ADD_TO_CONTEXT(addRefAsNonNull(ref, result));
            m_expressionStack.constructAndAppend(Type { TypeKind::Ref, ref.type().index() }, result);
            break;
        }
        case WasmEventKind::BrOnNull: {
            TypedExpression ref = pop("br_on_null"_s);
            ControlType& data = controlAtDepth(event.imm0);
            widenCondBranch(data);
            ExpressionType result;
            WASM_TRY_ADD_TO_CONTEXT(addBranchNull(data, ref, expressionStack(), false, result));
            m_expressionStack.constructAndAppend(Type { TypeKind::Ref, ref.type().index() }, result);
            break;
        }
        case WasmEventKind::BrOnNonNull: {
            TypedExpression ref = m_expressionStack.takeLast();
            m_expressionStack.constructAndAppend(Type { TypeKind::Ref, ref.type().index() }, ref.value());
            ControlType& data = controlAtDepth(event.imm0);
            widenCondBranch(data);
            ExpressionType unused;
            WASM_TRY_ADD_TO_CONTEXT(addBranchNull(data, ref, expressionStack(), true, unused));
            TypedExpression dropped = pop("br_on_non_null"_s);
            WASM_TRY_ADD_TO_CONTEXT(addDrop(dropped));
            break;
        }
        case WasmEventKind::RefEq: {
            TypedExpression ref0 = pop("ref.eq"_s);
            TypedExpression ref1 = pop("ref.eq"_s);
            ExpressionType result;
            WASM_TRY_ADD_TO_CONTEXT(addRefEq(ref0, ref1, result));
            m_expressionStack.constructAndAppend(Types::I32, result);
            break;
        }

        case WasmEventKind::Call:
        case WasmEventKind::TailCall: {
            FunctionSpaceIndex fnIdx(event.imm0);
            const auto& sig = m_info.rtt(m_info.typeSignatureIndexFromFunctionIndexSpace(fnIdx));
            ArgumentList args = popArgs(sig.argumentCount(), "Call"_s);
            ResultList results;
            if (event.kind == static_cast<uint16_t>(WasmEventKind::TailCall)) {
                WASM_TRY_ADD_TO_CONTEXT(addCall(m_callProfileIndex++, fnIdx, sig, args, results, CallType::TailCall));
                m_unreachableBlocks = 1;
            } else {
                WASM_TRY_ADD_TO_CONTEXT(addCall(m_callProfileIndex++, fnIdx, sig, args, results));
                pushCallResults(sig, results);
            }
            break;
        }
        case WasmEventKind::CallIndirect:
        case WasmEventKind::TailCallIndirect: {
            const auto& sig = m_info.rtt(TypeSignatureIndex(event.imm0));
            ArgumentList args = popArgs(static_cast<size_t>(sig.argumentCount()) + 1, "CallIndirect"_s);
            ResultList results;
            if (event.kind == static_cast<uint16_t>(WasmEventKind::TailCallIndirect)) {
                WASM_TRY_ADD_TO_CONTEXT(addCallIndirect(m_callProfileIndex++, static_cast<uint32_t>(event.imm1), sig, args, results, CallType::TailCall));
                m_unreachableBlocks = 1;
            } else {
                WASM_TRY_ADD_TO_CONTEXT(addCallIndirect(m_callProfileIndex++, static_cast<uint32_t>(event.imm1), sig, args, results));
                pushCallResults(sig, results);
            }
            break;
        }
        case WasmEventKind::CallRef:
        case WasmEventKind::TailCallRef: {
            const auto& sig = m_info.rtt(TypeSignatureIndex(event.imm0));
            ArgumentList args = popArgs(static_cast<size_t>(sig.argumentCount()) + 1, "CallRef"_s);
            ResultList results;
            if (event.kind == static_cast<uint16_t>(WasmEventKind::TailCallRef)) {
                WASM_TRY_ADD_TO_CONTEXT(addCallRef(m_callProfileIndex++, sig, args, results, CallType::TailCall));
                m_unreachableBlocks = 1;
            } else {
                WASM_TRY_ADD_TO_CONTEXT(addCallRef(m_callProfileIndex++, sig, args, results));
                pushCallResults(sig, results);
            }
            break;
        }

        case WasmEventKind::Block:
        case WasmEventKind::Loop:
        case WasmEventKind::If:
        case WasmEventKind::Try: {
            WasmEventKind k = static_cast<WasmEventKind>(event.kind);
            TypedExpression condition = (k == WasmEventKind::If) ? pop("if condition"_s) : TypedExpression { Types::Void, Context::emptyExpression() };
            BlockSignature sig = sink.unpackValidatedBlockSig(event.imm0, event.imm1);
            uint32_t argCount = sig.argumentCount();
            widenArgs(sig);
            ControlType control;
            auto argSpan = m_expressionStack.mutableSpan().last(argCount);
            if (k == WasmEventKind::Block)
                WASM_TRY_ADD_TO_CONTEXT(addBlock(WTF::move(sig), argSpan, control));
            else if (k == WasmEventKind::Loop)
                WASM_TRY_ADD_TO_CONTEXT(addLoop(WTF::move(sig), argSpan, control, m_loopIndex++));
            else if (k == WasmEventKind::If)
                WASM_TRY_ADD_TO_CONTEXT(addIf(condition, WTF::move(sig), argSpan, control));
            else
                WASM_TRY_ADD_TO_CONTEXT(addTry(WTF::move(sig), argSpan, control));
            pushControl(WTF::move(control), argCount, k == WasmEventKind::If);
            break;
        }
        case WasmEventKind::Else: {
            ControlEntry& entry = m_controlStack.last();
            widenResults(entry.controlData.signature());
            WASM_TRY_ADD_TO_CONTEXT(addElse(entry.controlData, m_expressionStack.mutableSpan().subspan(m_currentStackBegin)));
            m_expressionStack.shrink(m_currentStackBegin);
            m_expressionStack.append(entry.elseBlockStack.span());
            break;
        }
        case WasmEventKind::End: {
            ControlEntry data = m_controlStack.takeLast();
            if (ControlType::isIf(data.controlData)) {
                widenResults(data.controlData.signature());
                WASM_TRY_ADD_TO_CONTEXT(addElse(data.controlData, m_expressionStack.mutableSpan().subspan(m_currentStackBegin)));
                m_expressionStack.shrink(m_currentStackBegin);
                m_expressionStack.append(data.elseBlockStack.span());
            }
            widenResults(data.controlData.signature());
            uint32_t parentBegin = parentEntryBegin();
            WASM_TRY_ADD_TO_CONTEXT(endBlock(data, m_expressionStack.mutableSpan().subspan(parentBegin)));
            m_currentStackBegin = parentBegin;
            break;
        }
        case WasmEventKind::Br:
        case WasmEventKind::BrIf: {
            bool isCond = event.kind == static_cast<uint16_t>(WasmEventKind::BrIf);
            TypedExpression condition = isCond ? pop("br / br_if condition"_s) : TypedExpression { Types::Void, Context::emptyExpression() };
            if (!isCond)
                m_unreachableBlocks = 1;
            ControlType& data = controlAtDepth(event.imm0);
            if (isCond)
                widenCondBranch(data);
            WASM_TRY_ADD_TO_CONTEXT(addBranch(data, condition, expressionStack()));
            break;
        }
        case WasmEventKind::BrTable: {
            uint32_t auxStart = static_cast<uint32_t>(event.imm1);
            uint32_t count = static_cast<uint32_t>(event.imm3);
            RELEASE_ASSERT(static_cast<uint64_t>(auxStart) + static_cast<uint64_t>(count) <= auxU32.size());
            TypedExpression condition = pop("br_table condition"_s);
            ControlType& defaultTarget = controlAtDepth(event.imm0);
            Vector<ControlType*> targets(count, [&](size_t i) {
                return &controlAtDepth(auxU32[auxStart + i]);
            });
            WASM_TRY_ADD_TO_CONTEXT(addSwitch(condition, targets, defaultTarget, expressionStack()));
            m_unreachableBlocks = 1;
            break;
        }
        case WasmEventKind::Return:
            WASM_TRY_ADD_TO_CONTEXT(addReturn(m_controlStack[0].controlData, expressionStack()));
            m_unreachableBlocks = 1;
            break;
        case WasmEventKind::Unreachable:
            WASM_TRY_ADD_TO_CONTEXT(addUnreachable());
            m_unreachableBlocks = 1;
            break;
        case WasmEventKind::Catch: {
            const auto& exnSig = m_info.rtt(m_info.typeSignatureIndexFromExceptionIndexSpace(event.imm0));
            ControlEntry& entry = m_controlStack.last();
            widenResults(entry.controlData.signature());
            ResultList results;
            WASM_TRY_ADD_TO_CONTEXT(addCatch(event.imm0, exnSig, m_expressionStack.mutableSpan().subspan(m_currentStackBegin), entry.controlData, results));
            m_expressionStack.shrink(m_currentStackBegin);
            for (unsigned i = 0; i < exnSig.argumentCount(); ++i)
                m_expressionStack.constructAndAppend(exnSig.argumentType(i), results[i]);
            break;
        }
        case WasmEventKind::CatchAll: {
            ControlEntry& entry = m_controlStack.last();
            widenResults(entry.controlData.signature());
            WASM_TRY_ADD_TO_CONTEXT(addCatchAll(m_expressionStack.mutableSpan().subspan(m_currentStackBegin), entry.controlData));
            m_expressionStack.shrink(m_currentStackBegin);
            break;
        }
        case WasmEventKind::TryTable: {
            BlockSignature sig = sink.unpackValidatedBlockSig(event.imm0, event.imm1);
            uint32_t argCount = sig.argumentCount();
            widenArgs(sig);
            uint32_t auxStart = static_cast<uint32_t>(event.imm3 >> 32);
            uint32_t count = static_cast<uint32_t>(event.imm3 & 0xFFFFFFFFu);
            RELEASE_ASSERT(static_cast<uint64_t>(auxStart) + static_cast<uint64_t>(count) * 3ULL <= auxU32.size());
            Vector<CatchHandler> targets(count, [&](size_t i) -> CatchHandler {
                uint32_t kind = auxU32[auxStart + i * 3];
                uint32_t tag = auxU32[auxStart + i * 3 + 1];
                uint32_t controlIdx = auxU32[auxStart + i * 3 + 2];
                const RTT* rtt = kind < static_cast<uint32_t>(CatchKind::CatchAll)
                    ? &m_info.rtt(m_info.typeSignatureIndexFromExceptionIndexSpace(tag))
                    : nullptr;
                return { static_cast<CatchKind>(kind), tag, rtt, { controlIdx } };
            });
            ControlType block;
            WASM_TRY_ADD_TO_CONTEXT(addTryTable(WTF::move(sig), m_expressionStack.mutableSpan().last(argCount), targets, block));
            pushControl(WTF::move(block), argCount, false);
            break;
        }
        case WasmEventKind::Delegate: {
            ControlEntry entry = m_controlStack.takeLast();
            ControlType& targetData = controlAtDepth(event.imm0);
            WASM_TRY_ADD_TO_CONTEXT(addDelegate(targetData, entry.controlData));
            widenResults(entry.controlData.signature());
            uint32_t parentBegin = parentEntryBegin();
            WASM_TRY_ADD_TO_CONTEXT(endBlock(entry, m_expressionStack.mutableSpan().subspan(parentBegin)));
            m_currentStackBegin = parentBegin;
            break;
        }
        case WasmEventKind::Throw: {
            const auto& exnSig = m_info.rtt(m_info.typeSignatureIndexFromExceptionIndexSpace(event.imm0));
            ArgumentList args = popArgs(exnSig.argumentCount(), "Throw"_s);
            WASM_TRY_ADD_TO_CONTEXT(addThrow(event.imm0, args, expressionStack()));
            m_unreachableBlocks = 1;
            break;
        }
        case WasmEventKind::ThrowRef: {
            TypedExpression exnref = pop("exception reference"_s);
            WASM_TRY_ADD_TO_CONTEXT(addThrowRef(exnref, expressionStack()));
            m_unreachableBlocks = 1;
            break;
        }
        case WasmEventKind::Rethrow: {
            ControlType& data = controlAtDepth(event.imm0);
            WASM_TRY_ADD_TO_CONTEXT(addRethrow(event.imm0, data));
            m_unreachableBlocks = 1;
            break;
        }

        case WasmEventKind::UnreachableNoOp:
            m_unreachableBlocks = static_cast<uint32_t>(event.imm1);
            break;
        case WasmEventKind::ElseToUnreachable: {
            ControlEntry& data = m_controlStack.last();
            m_unreachableBlocks = 0;
            WASM_TRY_ADD_TO_CONTEXT(addElseToUnreachable(data.controlData));
            m_expressionStack.shrink(m_currentStackBegin);
            m_expressionStack.append(data.elseBlockStack.span());
            break;
        }
        case WasmEventKind::CatchToUnreachable: {
            const auto& exnSig = m_info.rtt(m_info.typeSignatureIndexFromExceptionIndexSpace(event.imm0));
            ControlEntry& data = m_controlStack.last();
            m_unreachableBlocks = 0;
            m_expressionStack.shrink(m_currentStackBegin);
            ResultList results;
            WASM_TRY_ADD_TO_CONTEXT(addCatchToUnreachable(event.imm0, exnSig, data.controlData, results));
            for (unsigned i = 0; i < exnSig.argumentCount(); ++i)
                m_expressionStack.constructAndAppend(exnSig.argumentType(i), results[i]);
            break;
        }
        case WasmEventKind::CatchAllToUnreachable: {
            ControlEntry& data = m_controlStack.last();
            m_unreachableBlocks = 0;
            m_expressionStack.shrink(m_currentStackBegin);
            WASM_TRY_ADD_TO_CONTEXT(addCatchAllToUnreachable(data.controlData));
            break;
        }
        case WasmEventKind::DelegateToUnreachable: {
            ControlEntry entry = m_controlStack.takeLast();
            m_unreachableBlocks = 0;
            ControlType& targetData = controlAtDepth(event.imm0);
            WASM_TRY_ADD_TO_CONTEXT(addDelegateToUnreachable(targetData, entry.controlData));
            m_expressionStack.shrink(m_currentStackBegin);
            const auto& sig = entry.controlData.signature();
            for (unsigned i = 0; i < sig.returnCount(); ++i)
                m_expressionStack.constructAndAppend(sig.returnType(i), Context::emptyExpression());
            uint32_t parentBegin = parentEntryBegin();
            WASM_TRY_ADD_TO_CONTEXT(addEndToUnreachable(entry, m_expressionStack.mutableSpan().subspan(parentBegin)));
            m_currentStackBegin = parentBegin;
            break;
        }
        case WasmEventKind::EndToUnreachable: {
            ControlEntry data = m_controlStack.takeLast();
            m_unreachableBlocks = 0;
            uint32_t parentBegin = parentEntryBegin();
            if (ControlType::isIf(data.controlData)) {
                WASM_TRY_ADD_TO_CONTEXT(addElseToUnreachable(data.controlData));
                m_expressionStack.shrink(m_currentStackBegin);
                m_expressionStack.append(data.elseBlockStack.span());
                widenResults(data.controlData.signature());
                WASM_TRY_ADD_TO_CONTEXT(endBlock(data, m_expressionStack.mutableSpan().subspan(parentBegin)));
            } else {
                m_expressionStack.shrink(m_currentStackBegin);
                const auto& sig = data.controlData.signature();
                for (unsigned i = 0; i < sig.returnCount(); ++i)
                    m_expressionStack.constructAndAppend(sig.returnType(i), Context::emptyExpression());
                WASM_TRY_ADD_TO_CONTEXT(addEndToUnreachable(data, m_expressionStack.mutableSpan().subspan(parentBegin)));
            }
            m_currentStackBegin = parentBegin;
            break;
        }

        case WasmEventKind::SIMDOp: {
#if ENABLE(B3_JIT)
            RELEASE_ASSERT(event.imm0 < wasmSimdOpTableSize);
            const auto& desc = wasmSimdOpTable[event.imm0];
            RELEASE_ASSERT(desc.valid);
            SIMDLaneOperation op = desc.op;
            SIMDLane lane = desc.lane;
            SIMDSignMode signMode = desc.signMode;

            uint8_t memoryIndex = static_cast<uint8_t>(event.imm3 & 0xFFu);
            uint8_t laneIndex = static_cast<uint8_t>((event.imm3 >> 8) & 0xFFu);
            uint64_t offset = event.imm1;
            SIMDInfo simdInfo { lane, signMode };
            ExpressionType result;
#define WASM_SIMD_EMIT(resultType, ctxCall) \
            do { \
                WASM_TRY_ADD_TO_CONTEXT(ctxCall); \
                m_expressionStack.constructAndAppend(resultType, result); \
            } while (false)

            switch (op) {
            case SIMDLaneOperation::Splat: {
                TypedExpression scalar = pop("select condition"_s);
                WASM_SIMD_EMIT(Types::V128, addSIMDSplat(lane, scalar, result));
                break;
            }
            case SIMDLaneOperation::Shr:
            case SIMDLaneOperation::Shl: {
                TypedExpression shift = pop("shift i32"_s);
                TypedExpression vector = pop("shift vector"_s);
                WASM_SIMD_EMIT(Types::V128, addSIMDShift(op, simdInfo, vector, shift, result));
                break;
            }
            case SIMDLaneOperation::ExtmulLow:
            case SIMDLaneOperation::ExtmulHigh: {
                TypedExpression rhs = pop("rhs"_s);
                TypedExpression lhs = pop("lhs"_s);
                WASM_SIMD_EMIT(Types::V128, addSIMDExtmul(op, simdInfo, lhs, rhs, result));
                break;
            }
            case SIMDLaneOperation::Load:
            case SIMDLaneOperation::LoadSplat8:
            case SIMDLaneOperation::LoadSplat16:
            case SIMDLaneOperation::LoadSplat32:
            case SIMDLaneOperation::LoadSplat64: {
                TypedExpression pointer = pop("simd memory op pointer"_s);
                if (op == SIMDLaneOperation::Load)
                    WASM_SIMD_EMIT(Types::V128, addSIMDLoad(pointer, offset, result, memoryIndex));
                else
                    WASM_SIMD_EMIT(Types::V128, addSIMDLoadSplat(op, pointer, offset, result, memoryIndex));
                break;
            }
            case SIMDLaneOperation::Store: {
                TypedExpression val = pop("val"_s);
                TypedExpression pointer = pop("simd memory op pointer"_s);
                WASM_TRY_ADD_TO_CONTEXT(addSIMDStore(val, pointer, offset, memoryIndex));
                break;
            }
            case SIMDLaneOperation::LoadLane8:
            case SIMDLaneOperation::LoadLane16:
            case SIMDLaneOperation::LoadLane32:
            case SIMDLaneOperation::LoadLane64:
            case SIMDLaneOperation::StoreLane8:
            case SIMDLaneOperation::StoreLane16:
            case SIMDLaneOperation::StoreLane32:
            case SIMDLaneOperation::StoreLane64: {
                bool isLoad = op == SIMDLaneOperation::LoadLane8 || op == SIMDLaneOperation::LoadLane16 || op == SIMDLaneOperation::LoadLane32 || op == SIMDLaneOperation::LoadLane64;
                TypedExpression vector = pop("vector"_s);
                TypedExpression pointer = pop("simd memory op pointer"_s);
                if (isLoad)
                    WASM_SIMD_EMIT(Types::V128, addSIMDLoadLane(op, pointer, vector, offset, laneIndex, result, memoryIndex));
                else
                    WASM_TRY_ADD_TO_CONTEXT(addSIMDStoreLane(op, pointer, vector, offset, laneIndex, memoryIndex));
                break;
            }
            case SIMDLaneOperation::LoadExtend8U:
            case SIMDLaneOperation::LoadExtend8S:
            case SIMDLaneOperation::LoadExtend16U:
            case SIMDLaneOperation::LoadExtend16S:
            case SIMDLaneOperation::LoadExtend32U:
            case SIMDLaneOperation::LoadExtend32S: {
                TypedExpression pointer = pop("simd memory op pointer"_s);
                WASM_SIMD_EMIT(Types::V128, addSIMDLoadExtend(op, pointer, offset, result, memoryIndex));
                break;
            }
            case SIMDLaneOperation::LoadPad32:
            case SIMDLaneOperation::LoadPad64: {
                TypedExpression pointer = pop("simd memory op pointer"_s);
                WASM_SIMD_EMIT(Types::V128, addSIMDLoadPad(op, pointer, offset, result, memoryIndex));
                break;
            }
            case SIMDLaneOperation::ExtractLane: {
                TypedExpression v = pop("vector argument"_s);
                WASM_SIMD_EMIT(simdScalarType(lane), addSIMDExtractLane(simdInfo, laneIndex, v, result));
                break;
            }
            case SIMDLaneOperation::ReplaceLane: {
                TypedExpression s = pop("scalar argument"_s);
                TypedExpression v = pop("vector argument"_s);
                WASM_SIMD_EMIT(Types::V128, addSIMDReplaceLane(simdInfo, laneIndex, v, s, result));
                break;
            }
            case SIMDLaneOperation::Bitmask:
            case SIMDLaneOperation::AnyTrue:
            case SIMDLaneOperation::AllTrue: {
                TypedExpression v = pop("vector argument"_s);
                WASM_SIMD_EMIT(Types::I32, addSIMDI_V(op, simdInfo, v, result));
                break;
            }
            case SIMDLaneOperation::ExtaddPairwise:
            case SIMDLaneOperation::Convert:
            case SIMDLaneOperation::ConvertLow:
            case SIMDLaneOperation::ExtendHigh:
            case SIMDLaneOperation::ExtendLow:
            case SIMDLaneOperation::TruncSat:
            case SIMDLaneOperation::RelaxedTruncSat:
            case SIMDLaneOperation::Not:
            case SIMDLaneOperation::Demote:
            case SIMDLaneOperation::Promote:
            case SIMDLaneOperation::Abs:
            case SIMDLaneOperation::Neg:
            case SIMDLaneOperation::Popcnt:
            case SIMDLaneOperation::Ceil:
            case SIMDLaneOperation::Floor:
            case SIMDLaneOperation::Trunc:
            case SIMDLaneOperation::Nearest:
            case SIMDLaneOperation::Sqrt: {
                TypedExpression v = pop("vector argument"_s);
                WASM_SIMD_EMIT(Types::V128, addSIMDV_V(op, simdInfo, v, result));
                break;
            }
            case SIMDLaneOperation::BitwiseSelect:
            case SIMDLaneOperation::RelaxedLaneSelect: {
                TypedExpression c = pop("vector argument"_s);
                TypedExpression v2 = pop("vector argument"_s);
                TypedExpression v1 = pop("vector argument"_s);
                WASM_SIMD_EMIT(Types::V128, addSIMDBitwiseSelect(v1, v2, c, result));
                break;
            }
            case SIMDLaneOperation::GreaterThan:
            case SIMDLaneOperation::GreaterThanOrEqual:
            case SIMDLaneOperation::LessThan:
            case SIMDLaneOperation::LessThanOrEqual:
            case SIMDLaneOperation::Equal:
            case SIMDLaneOperation::NotEqual: {
                TypedExpression rhs = pop("vector argument"_s);
                TypedExpression lhs = pop("vector argument"_s);
                WASM_SIMD_EMIT(Types::V128, addSIMDRelOp(op, simdInfo, lhs, rhs, wasmSimdRelArg(op, lane, signMode), result));
                break;
            }
            case SIMDLaneOperation::RelaxedMAdd:
            case SIMDLaneOperation::RelaxedNMAdd:
            case SIMDLaneOperation::RelaxedDotI8x16I7x16Add: {
                TypedExpression c = pop("vector argument"_s);
                TypedExpression b = pop("vector argument"_s);
                TypedExpression a = pop("vector argument"_s);
                WASM_SIMD_EMIT(Types::V128, addSIMDRelaxedFMA(op, simdInfo, a, b, c, result));
                break;
            }
            default: {
                TypedExpression b = pop("vector argument"_s);
                TypedExpression a = pop("vector argument"_s);
                WASM_SIMD_EMIT(Types::V128, addSIMDV_VV(op, simdInfo, a, b, result));
                break;
            }
            }
#undef WASM_SIMD_EMIT
            break;
#else
            RELEASE_ASSERT_NOT_REACHED();
#endif
        }

        default:
            if (event.kind >= static_cast<uint16_t>(WasmEventKind::AtomicLoad) && event.kind <= static_cast<uint16_t>(WasmEventKind::SIMDShuffle))
                WASM_FAIL_IF_HELPER_FAILS(replaySIMDOrAtomicEvent(event));
            else
                WASM_FAIL_IF_HELPER_FAILS(replayGCEvent(event));
            break;
        }

        if (event.flags & WasmEventFlagCallDid)
            m_context.didParseOpcode();
    }
    return { };
}

template<typename Context>
auto FunctionParser<Context>::replaySIMDOrAtomicEvent(const WasmParsedEvent& event) -> PartialResult
{
    uint8_t memoryIndex = static_cast<uint8_t>(event.imm3 & 0xFFu);
    switch (static_cast<WasmEventKind>(event.kind)) {
    case WasmEventKind::AtomicLoad: {
        ExtAtomicOpType op = static_cast<ExtAtomicOpType>(event.imm0);
        TypedExpression pointer = replayPop("load pointer"_s);
        ExpressionType result;
        switch (op) {
#define CREATE_CASE(name, id, b3op, inc, memoryType) \
        case ExtAtomicOpType::name: \
            WASM_TRY_ADD_TO_CONTEXT(atomicLoad(op, Types::memoryType, pointer, result, event.imm1, memoryIndex)); \
            m_expressionStack.constructAndAppend(Types::memoryType, result); \
            break;
            FOR_EACH_WASM_EXT_ATOMIC_LOAD_OP(CREATE_CASE)
#undef CREATE_CASE
        default:
            RELEASE_ASSERT_NOT_REACHED();
        }
        return { };
    }
    case WasmEventKind::AtomicStore: {
        ExtAtomicOpType op = static_cast<ExtAtomicOpType>(event.imm0);
        TypedExpression value = replayPop("store value"_s);
        TypedExpression pointer = replayPop("store pointer"_s);
        WASM_TRY_ADD_TO_CONTEXT(atomicStore(op, value.type(), pointer, value, event.imm1, memoryIndex));
        return { };
    }
    case WasmEventKind::AtomicBinaryRMW: {
        ExtAtomicOpType op = static_cast<ExtAtomicOpType>(event.imm0);
        TypedExpression value = replayPop("value"_s);
        TypedExpression pointer = replayPop("pointer"_s);
        ExpressionType result;
        WASM_TRY_ADD_TO_CONTEXT(atomicBinaryRMW(op, value.type(), pointer, value, result, event.imm1, memoryIndex));
        m_expressionStack.constructAndAppend(value.type(), result);
        return { };
    }
    case WasmEventKind::AtomicCompareExchange: {
        ExtAtomicOpType op = static_cast<ExtAtomicOpType>(event.imm0);
        TypedExpression value = replayPop("value"_s);
        TypedExpression expected = replayPop("expected"_s);
        TypedExpression pointer = replayPop("pointer"_s);
        ExpressionType result;
        WASM_TRY_ADD_TO_CONTEXT(atomicCompareExchange(op, value.type(), pointer, expected, value, result, event.imm1, memoryIndex));
        m_expressionStack.constructAndAppend(value.type(), result);
        return { };
    }
    case WasmEventKind::AtomicWait: {
        ExtAtomicOpType op = static_cast<ExtAtomicOpType>(event.imm0);
        TypedExpression timeout = replayPop("timeout"_s);
        TypedExpression value = replayPop("value"_s);
        TypedExpression pointer = replayPop("pointer"_s);
        ExpressionType result;
        WASM_TRY_ADD_TO_CONTEXT(atomicWait(op, pointer, value, timeout, result, event.imm1, memoryIndex));
        m_expressionStack.constructAndAppend(Types::I32, result);
        return { };
    }
    case WasmEventKind::AtomicNotify: {
        ExtAtomicOpType op = static_cast<ExtAtomicOpType>(event.imm0);
        TypedExpression count = replayPop("count"_s);
        TypedExpression pointer = replayPop("pointer"_s);
        ExpressionType result;
        WASM_TRY_ADD_TO_CONTEXT(atomicNotify(op, pointer, count, result, event.imm1, memoryIndex));
        m_expressionStack.constructAndAppend(Types::I32, result);
        return { };
    }
    case WasmEventKind::AtomicFence: {
        WASM_TRY_ADD_TO_CONTEXT(atomicFence(ExtAtomicOpType::AtomicFence, 0));
        return { };
    }

    case WasmEventKind::SIMDConst: {
#if ENABLE(B3_JIT)
        v128_t constant;
        constant.u64x2[0] = event.imm1;
        constant.u64x2[1] = event.imm3;
        m_expressionStack.constructAndAppend(Types::V128, m_context.addSIMDConstant(constant));
        return { };
#else
        RELEASE_ASSERT_NOT_REACHED();
#endif
    }
    case WasmEventKind::SIMDShuffle: {
#if ENABLE(B3_JIT)
        v128_t imm;
        imm.u64x2[0] = event.imm1;
        imm.u64x2[1] = event.imm3;
        TypedExpression b = replayPop("vector argument"_s);
        TypedExpression a = replayPop("vector argument"_s);
        ExpressionType result;
        WASM_TRY_ADD_TO_CONTEXT(addSIMDShuffle(imm, a, b, result));
        m_expressionStack.constructAndAppend(Types::V128, result);
        return { };
#else
        RELEASE_ASSERT_NOT_REACHED();
#endif
    }
    default:
        RELEASE_ASSERT_NOT_REACHED();
    }
}

template<typename Context>
auto FunctionParser<Context>::replayGCEvent(const WasmParsedEvent& event) -> PartialResult
{
    auto resolveHeapType = [&](int32_t heapType) -> TypeIndex {
        if (isTypeIndexHeapType(heapType))
            return m_info.rtt(TypeSignatureIndex(static_cast<uint32_t>(heapType))).asTypeIndex();
        return typeIndexFromTypeKind(static_cast<TypeKind>(heapType));
    };

    switch (static_cast<WasmEventKind>(event.kind)) {
    case WasmEventKind::RefI31: {
        TypedExpression value = replayPop("ref.i31"_s);
        ExpressionType result;
        WASM_TRY_ADD_TO_CONTEXT(addRefI31(value, result));
        m_expressionStack.constructAndAppend(Type { TypeKind::Ref, typeIndexFromTypeKind(TypeKind::I31ref) }, result);
        return { };
    }
    case WasmEventKind::I31Get: {
        bool isSigned = static_cast<ExtGCOpType>(event.imm0) == ExtGCOpType::I31GetS;
        TypedExpression ref = replayPop(isSigned ? "i31.get_s"_s : "i31.get_u"_s);
        ExpressionType result;
        if (isSigned)
            WASM_TRY_ADD_TO_CONTEXT(addI31GetS(ref, result));
        else
            WASM_TRY_ADD_TO_CONTEXT(addI31GetU(ref, result));
        m_expressionStack.constructAndAppend(Types::I32, result);
        return { };
    }
    case WasmEventKind::ArrayNew: {
        uint32_t typeIdx = static_cast<uint32_t>(event.imm1);
        const auto& rtt = m_info.rtt(TypeSignatureIndex(typeIdx));
        TypedExpression size = replayPop("array.new"_s);
        TypedExpression value = replayPop("array.new"_s);
        ExpressionType result;
        WASM_TRY_ADD_TO_CONTEXT(addArrayNew(TypeSignatureIndex(typeIdx), size, value, result));
        m_expressionStack.constructAndAppend(Type { TypeKind::Ref, rtt.asTypeIndex() }, result);
        return { };
    }
    case WasmEventKind::ArrayNewDefault: {
        uint32_t typeIdx = static_cast<uint32_t>(event.imm1);
        const auto& rtt = m_info.rtt(TypeSignatureIndex(typeIdx));
        TypedExpression size = replayPop("array.new_default"_s);
        ExpressionType result;
        WASM_TRY_ADD_TO_CONTEXT(addArrayNewDefault(TypeSignatureIndex(typeIdx), size, result));
        m_expressionStack.constructAndAppend(Type { TypeKind::Ref, rtt.asTypeIndex() }, result);
        return { };
    }
    case WasmEventKind::ArrayNewFixed: {
        uint32_t typeIdx = static_cast<uint32_t>(event.imm1);
        const auto& rtt = m_info.rtt(TypeSignatureIndex(typeIdx));
        ArgumentList args = replayPopArgs(static_cast<size_t>(event.imm3), "array.new_fixed"_s);
        ExpressionType result;
        WASM_TRY_ADD_TO_CONTEXT(addArrayNewFixed(TypeSignatureIndex(typeIdx), args, result));
        m_expressionStack.constructAndAppend(Type { TypeKind::Ref, rtt.asTypeIndex() }, result);
        return { };
    }
    case WasmEventKind::ArrayNewData:
    case WasmEventKind::ArrayNewElem: {
        bool isData = event.kind == static_cast<uint16_t>(WasmEventKind::ArrayNewData);
        uint32_t typeIdx = static_cast<uint32_t>(event.imm1);
        const auto& rtt = m_info.rtt(TypeSignatureIndex(typeIdx));
        uint32_t segIdx = static_cast<uint32_t>(event.imm3);
        TypedExpression size = replayPop(isData ? "array.new_data"_s : "array.new_elem"_s);
        TypedExpression offset = replayPop(isData ? "array.new_data"_s : "array.new_elem"_s);
        ExpressionType result;
        if (isData)
            WASM_TRY_ADD_TO_CONTEXT(addArrayNewData(TypeSignatureIndex(typeIdx), segIdx, size, offset, result));
        else
            WASM_TRY_ADD_TO_CONTEXT(addArrayNewElem(TypeSignatureIndex(typeIdx), segIdx, size, offset, result));
        m_expressionStack.constructAndAppend(Type { TypeKind::Ref, rtt.asTypeIndex() }, result);
        return { };
    }
    case WasmEventKind::ArrayGet: {
        ExtGCOpType op = static_cast<ExtGCOpType>(event.imm0);
        uint32_t typeIdx = static_cast<uint32_t>(event.imm1);
        const auto& rtt = m_info.rtt(TypeSignatureIndex(typeIdx));
        TypedExpression index = replayPop("array.get"_s);
        TypedExpression arrayref = replayPop("array.get"_s);
        ExpressionType result;
        WASM_TRY_ADD_TO_CONTEXT(addArrayGet(op, TypeSignatureIndex(typeIdx), arrayref, index, result));
        m_expressionStack.constructAndAppend(rtt.elementType().type.unpacked(), result);
        return { };
    }
    case WasmEventKind::ArraySet: {
        uint32_t typeIdx = static_cast<uint32_t>(event.imm1);
        TypedExpression value = replayPop("array.set"_s);
        TypedExpression index = replayPop("array.set"_s);
        TypedExpression arrayref = replayPop("array.set"_s);
        WASM_TRY_ADD_TO_CONTEXT(addArraySet(TypeSignatureIndex(typeIdx), arrayref, index, value));
        return { };
    }
    case WasmEventKind::ArrayLen: {
        TypedExpression arrayref = replayPop("array.len"_s);
        ExpressionType result;
        WASM_TRY_ADD_TO_CONTEXT(addArrayLen(arrayref, result));
        m_expressionStack.constructAndAppend(Types::I32, result);
        return { };
    }
    case WasmEventKind::ArrayFill: {
        uint32_t typeIdx = static_cast<uint32_t>(event.imm1);
        TypedExpression size = replayPop("array.fill"_s);
        TypedExpression value = replayPop("array.fill"_s);
        TypedExpression offset = replayPop("array.fill"_s);
        TypedExpression arrayref = replayPop("array.fill"_s);
        WASM_TRY_ADD_TO_CONTEXT(addArrayFill(TypeSignatureIndex(typeIdx), arrayref, offset, value, size));
        return { };
    }
    case WasmEventKind::ArrayCopy: {
        uint32_t dstIdx = static_cast<uint32_t>(event.imm1);
        uint32_t srcIdx = static_cast<uint32_t>(event.imm3);
        TypedExpression size = replayPop("array.copy"_s);
        TypedExpression srcOffset = replayPop("array.copy"_s);
        TypedExpression src = replayPop("array.copy"_s);
        TypedExpression dstOffset = replayPop("array.copy"_s);
        TypedExpression dst = replayPop("array.copy"_s);
        WASM_TRY_ADD_TO_CONTEXT(addArrayCopy(TypeSignatureIndex(dstIdx), dst, dstOffset, TypeSignatureIndex(srcIdx), src, srcOffset, size));
        return { };
    }
    case WasmEventKind::ArrayInitElem:
    case WasmEventKind::ArrayInitData: {
        bool isData = event.kind == static_cast<uint16_t>(WasmEventKind::ArrayInitData);
        uint32_t typeIdx = static_cast<uint32_t>(event.imm1);
        uint32_t segIdx = static_cast<uint32_t>(event.imm3);
        TypedExpression size = replayPop(isData ? "array.init_data"_s : "array.init_elem"_s);
        TypedExpression srcOffset = replayPop(isData ? "array.init_data"_s : "array.init_elem"_s);
        TypedExpression dstOffset = replayPop(isData ? "array.init_data"_s : "array.init_elem"_s);
        TypedExpression dst = replayPop(isData ? "array.init_data"_s : "array.init_elem"_s);
        if (isData)
            WASM_TRY_ADD_TO_CONTEXT(addArrayInitData(TypeSignatureIndex(typeIdx), dst, dstOffset, segIdx, srcOffset, size));
        else
            WASM_TRY_ADD_TO_CONTEXT(addArrayInitElem(TypeSignatureIndex(typeIdx), dst, dstOffset, segIdx, srcOffset, size));
        return { };
    }
    case WasmEventKind::StructNew: {
        uint32_t typeIdx = static_cast<uint32_t>(event.imm1);
        const auto& rtt = m_info.rtt(TypeSignatureIndex(typeIdx));
        ArgumentList args = replayPopArgs(rtt.fieldCount(), "struct.new"_s);
        ExpressionType result;
        WASM_TRY_ADD_TO_CONTEXT(addStructNew(TypeSignatureIndex(typeIdx), args, result));
        m_expressionStack.constructAndAppend(Type { TypeKind::Ref, rtt.asTypeIndex() }, result);
        return { };
    }
    case WasmEventKind::StructNewDefault: {
        uint32_t typeIdx = static_cast<uint32_t>(event.imm1);
        const auto& rtt = m_info.rtt(TypeSignatureIndex(typeIdx));
        ExpressionType result;
        WASM_TRY_ADD_TO_CONTEXT(addStructNewDefault(TypeSignatureIndex(typeIdx), result));
        m_expressionStack.constructAndAppend(Type { TypeKind::Ref, rtt.asTypeIndex() }, result);
        return { };
    }
    case WasmEventKind::StructGet: {
        ExtGCOpType op = static_cast<ExtGCOpType>(event.imm0);
        const auto& rtt = m_info.rtt(TypeSignatureIndex(static_cast<uint32_t>(event.imm1)));
        uint32_t fieldIndex = static_cast<uint32_t>(event.imm3);
        TypedExpression structRef = replayPop("struct reference"_s);
        ExpressionType result;
        WASM_TRY_ADD_TO_CONTEXT(addStructGet(op, structRef, rtt, fieldIndex, result));
        m_expressionStack.constructAndAppend(rtt.field(fieldIndex).type.unpacked(), result);
        return { };
    }
    case WasmEventKind::StructSet: {
        const auto& rtt = m_info.rtt(TypeSignatureIndex(static_cast<uint32_t>(event.imm1)));
        uint32_t fieldIndex = static_cast<uint32_t>(event.imm3);
        TypedExpression value = replayPop("struct.set value"_s);
        TypedExpression structRef = replayPop("struct reference"_s);
        WASM_TRY_ADD_TO_CONTEXT(addStructSet(structRef, rtt, fieldIndex, value));
        return { };
    }
    case WasmEventKind::RefTestOrCast: {
        ExtGCOpType op = static_cast<ExtGCOpType>(event.imm0);
        bool isCast = op == ExtGCOpType::RefCast || op == ExtGCOpType::RefCastNull;
        bool allowNull = op == ExtGCOpType::RefCastNull || op == ExtGCOpType::RefTestNull;
        int32_t heapType = static_cast<int32_t>(static_cast<int64_t>(event.imm1));
        TypedExpression ref = replayPop(isCast ? "ref.cast"_s : "ref.test"_s);
        ExpressionType result;
        if (isCast) {
            WASM_TRY_ADD_TO_CONTEXT(addRefCast(ref, allowNull, heapType, result));
            m_expressionStack.constructAndAppend(Type { allowNull ? TypeKind::RefNull : TypeKind::Ref, resolveHeapType(heapType) }, result);
        } else {
            WASM_TRY_ADD_TO_CONTEXT(addRefTest(ref, allowNull, heapType, false, result));
            m_expressionStack.constructAndAppend(Types::I32, result);
        }
        return { };
    }
    case WasmEventKind::BrOnCast: {
        bool hasNull1 = !!(event.imm3 & 1u);
        bool hasNull2 = !!(event.imm3 & 2u);
        bool isFail = static_cast<ExtGCOpType>(event.imm0) == ExtGCOpType::BrOnCastFail;
        uint32_t targetDepth = static_cast<uint32_t>(event.imm1);
        int32_t heapType1 = static_cast<int32_t>(static_cast<uint32_t>(event.imm1 >> 32));
        int32_t heapType2 = static_cast<int32_t>(static_cast<uint32_t>(event.imm3 >> 32));
        TypeIndex typeIndex1 = resolveHeapType(heapType1);
        TypeIndex typeIndex2 = resolveHeapType(heapType2);
        Type targetType = Type { hasNull2 ? TypeKind::RefNull : TypeKind::Ref, typeIndex2 };
        TypedExpression ref = m_expressionStack.takeLast();
        Type narrowed = Type { hasNull1 && !hasNull2 ? TypeKind::RefNull : TypeKind::Ref, typeIndex1 };
        m_expressionStack.constructAndAppend(!isFail ? targetType : narrowed, ref.value());
        ControlType& data = m_controlStack[m_controlStack.size() - 1 - targetDepth].controlData;
        uint32_t arity = data.branchTargetArity();
        uint32_t base = m_expressionStack.size() - arity;
        for (uint32_t i = 0; i < arity; ++i)
            m_expressionStack[base + i].setType(data.branchTargetType(i));
        m_expressionStack.takeLast();
        m_expressionStack.constructAndAppend(!isFail ? narrowed : targetType, ref.value());
        WASM_TRY_ADD_TO_CONTEXT(addBranchCast(data, ref, expressionStack(), hasNull2, heapType2, isFail));
        return { };
    }
    case WasmEventKind::ConvertExternAny: {
        bool isAnyConvertExtern = static_cast<ExtGCOpType>(event.imm0) == ExtGCOpType::AnyConvertExtern;
        TypedExpression reference = replayPop(isAnyConvertExtern ? "any.convert_extern"_s : "extern.convert_any"_s);
        ExpressionType result;
        if (isAnyConvertExtern) {
            WASM_TRY_ADD_TO_CONTEXT(addAnyConvertExtern(reference, result));
            m_expressionStack.constructAndAppend(anyrefType(reference.type().isNullable()), result);
        } else {
            WASM_TRY_ADD_TO_CONTEXT(addExternConvertAny(reference, result));
            m_expressionStack.constructAndAppend(externrefType(reference.type().isNullable()), result);
        }
        return { };
    }
    default:
        RELEASE_ASSERT_NOT_REACHED();
    }
}

#undef WASM_TRY_ADD_TO_CONTEXT

#endif // !WASM_FUNCTION_SINK_STATE_ONLY

} } // namespace JSC::Wasm

#endif // ENABLE(WEBASSEMBLY)
