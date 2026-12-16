/*
 * Copyright (C) 2016-2023 Apple Inc. All rights reserved.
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
#include "WasmTypeDefinition.h"

#if ENABLE(WEBASSEMBLY)

#include "BytecodeGeneratorContext.h"
#include "JSBigIntSwiftDigits.h"
#include "JSCJSValueInlines.h"
#include "JSWebAssemblyArray.h"
#include "JSWebAssemblyException.h"
#include "JSWebAssemblyStruct.h"
#include "Options.h"
#include "ParserSwiftTypes.h"
#include "TemporalSwiftBoundary.h"
#include "WasmCallee.h"
#include "WasmCallingConvention.h"
#include "WasmFormat.h"
#include "WasmIPIntGenerator.h"
#include "WasmSwiftBoundary.h"
#include "WasmTypeDefinitionInlines.h"
#include "WebAssemblyFunctionBase.h"
#include "YarrInterpreterSwiftTypes.h"
#include <wtf/CommaPrinter.h>
#include <wtf/DataLog.h>
#include <wtf/FastMalloc.h>
#include <wtf/StringPrintStream.h>
#include <wtf/TZoneMallocInlines.h>

#include "JSCSwift-Swift.h"

WTF_ALLOW_UNSAFE_BUFFER_USAGE_BEGIN

namespace JSC { namespace Wasm {

WTF_MAKE_TZONE_ALLOCATED_IMPL(TypeInformation);

static WasmTypeDesc toWasmTypeDesc(Type type)
{
    WasmTypeDesc desc { };
    desc.kind = static_cast<int8_t>(type.kind());
    desc.index = type.index();
    desc.concreteRTTKind = 0xFF;
    if (isRefType(type)) {
        if (isAbstractTypeIndex(type.index())) {
            desc.isAbstract = 1;
            desc.abstractHeapKind = static_cast<int8_t>(typeIndexAsTypeKind(type.index()));
        } else if (isPlaceholderRef(type.index())) {
            desc.isProjection = 1;
        } else if (type.index() != invalidTypeIndex) {
            if (const RTT* rtt = TypeInformation::tryGetRTTUnretained(type.index()))
                desc.concreteRTTKind = static_cast<uint8_t>(rtt->kind());
        }
    }
    return desc;
}

class WasmRecGroupViewState final : public WasmRecGroupView {
    WTF_MAKE_NONCOPYABLE(WasmRecGroupViewState);
    WTF_FORBID_HEAP_ALLOCATION;
public:
    explicit WasmRecGroupViewState(const RTTGroup& group)
        : m_group(&group)
    { }

    explicit WasmRecGroupViewState(const RTT& single)
        : m_single(&single)
    { }

    const RTT& member(uint32_t index) const
    {
        if (m_group) {
            RELEASE_ASSERT(index < m_group->rtts().size());
            return m_group->rtts()[index].get();
        }
        RELEASE_ASSERT(!index && m_single);
        return *m_single;
    }

    std::pair<bool, uint64_t> encodeRTTPtr(const RTT* rtt) const
    {
        if (m_group && rtt->canonicalGroup() == m_group)
            return { true, rtt->canonicalIndexInGroup() };
        if (m_single && rtt == m_single)
            return { true, 0 };
        return { false, std::bit_cast<uintptr_t>(rtt) };
    }

    SUPPRESS_UNCOUNTED_MEMBER const RTTGroup* m_group { nullptr };
    SUPPRESS_UNCOUNTED_MEMBER const RTT* m_single { nullptr };
};

uint32_t WasmRecGroupView::groupSize() const
{
    const auto& state = static_cast<const WasmRecGroupViewState&>(*this);
    return state.m_group ? static_cast<uint32_t>(state.m_group->rtts().size()) : 1;
}

WasmRTTHeader WasmRecGroupView::rttHeader(uint32_t memberIndex) const
{
    const auto& state = static_cast<const WasmRecGroupViewState&>(*this);
    const RTT& rtt = state.member(memberIndex);
    WasmRTTHeader header { };
    header.kind = static_cast<WasmRTTKind>(rtt.kind());
    header.isFinal = rtt.isFinalType();
    header.displayDepth = rtt.displaySizeExcludingThis();
    header.cachedHash = rtt.hashMayBeEmpty();
    if (rtt.displaySizeExcludingThis()) {
        header.hasSupertype = true;
        auto [isIntra, ref] = state.encodeRTTPtr(rtt.displayEntry(rtt.displaySizeExcludingThis() - 1));
        header.superIsIntraGroup = isIntra;
        header.superRef = ref;
    }
    switch (rtt.kind()) {
    case RTTKind::Function: {
        const auto& p = rtt.functionPayload();
        header.countA = p.argumentCount();
        header.countB = p.returnCount();
        header.flags = (p.argumentsOrResultsIncludeI64() ? 1u : 0u)
            | (p.argumentsOrResultsIncludeV128() ? 2u : 0u)
            | (p.argumentsOrResultsIncludeExnref() ? 4u : 0u);
        break;
    }
    case RTTKind::Struct:
        header.countA = rtt.structPayload().fieldCount();
        break;
    case RTTKind::Array:
        header.countA = 1;
        break;
    }
    return header;
}

WasmEncodedFieldBatch WasmRecGroupView::rttSlotBatch(uint32_t memberIndex, uint32_t startSlot, bool encodeIntraGroup) const
{
    const auto& state = static_cast<const WasmRecGroupViewState&>(*this);
    const RTT& rtt = state.member(memberIndex);
    RTTKind rttKind = rtt.kind();
    uint32_t total = 1;
    if (rttKind == RTTKind::Function)
        total = rtt.functionPayload().argumentCount() + rtt.functionPayload().returnCount();
    else if (rttKind == RTTKind::Struct)
        total = rtt.structPayload().fieldCount();

    WasmEncodedFieldBatch batch;
    uint32_t remaining = startSlot < total ? std::min<uint32_t>(8, total - startSlot) : 0;
    batch.count = remaining;

    for (uint32_t i = 0; i < remaining; ++i) {
        uint32_t slotIndex = startSlot + i;
        WasmEncodedField* dst = nullptr;
        switch (i) {
        case 0:
            dst = &batch.f0;
            break;
        case 1:
            dst = &batch.f1;
            break;
        case 2:
            dst = &batch.f2;
            break;
        case 3:
            dst = &batch.f3;
            break;
        case 4:
            dst = &batch.f4;
            break;
        case 5:
            dst = &batch.f5;
            break;
        case 6:
            dst = &batch.f6;
            break;
        default:
            dst = &batch.f7;
            break;
        }
        WasmEncodedField& out = *dst;
        out.kind = 0;
        out.abstractOrPackedKind = 0;
        out.concreteRTTKind = 0xFF;
        out.indexOrRef = 0;
        uint8_t flags = 0;
        Type t;
        const RTT* anchor = nullptr;
        if (rttKind == RTTKind::Function) {
            const auto& p = rtt.functionPayload();
            const auto& slot = slotIndex < p.argumentCount() ? p.argumentSlot(slotIndex) : p.returnSlot(slotIndex - p.argumentCount());
            t = slot.type;
            anchor = slot.rttAnchor.get();
        } else {
            FieldType f;
            if (rttKind == RTTKind::Struct) {
                const auto& entry = rtt.structPayload().fieldEntry(slotIndex);
                f = entry.type;
                anchor = entry.rttAnchor.get();
            } else {
                f = rtt.arrayPayload().elementType();
                anchor = rtt.arrayPayload().elementTypeAnchorPtr();
            }
            if (static_cast<uint8_t>(f.mutability))
                flags |= 8;
            if (f.type.is<PackedType>()) {
                out.abstractOrPackedKind = static_cast<int8_t>(f.type.as<PackedType>());
                out.flags = flags | 4;
                continue;
            }
            t = f.type.as<Type>();
        }
        out.kind = static_cast<int8_t>(t.kind());
        out.indexOrRef = t.index();
        if (isRefType(t)) {
            if (isAbstractTypeIndex(t.index())) {
                flags |= 1;
                out.abstractOrPackedKind = static_cast<int8_t>(typeIndexAsTypeKind(t.index()));
            } else if (isPlaceholderRef(t.index())) {
                flags |= 2;
            } else if (anchor) {
                out.concreteRTTKind = static_cast<uint8_t>(anchor->kind());
                if (encodeIntraGroup) {
                    auto [isIntra, ref] = state.encodeRTTPtr(anchor);
                    if (isIntra)
                        flags |= 16;
                    out.indexOrRef = ref;
                }
            } else if (t.index() != invalidTypeIndex) {
                if (const RTT* targetRTT = TypeInformation::tryGetRTTUnretained(t.index())) {
                    out.concreteRTTKind = static_cast<uint8_t>(targetRTT->kind());
                    if (encodeIntraGroup) {
                        auto [isIntra, ref] = state.encodeRTTPtr(targetRTT);
                        if (isIntra)
                            flags |= 16;
                        out.indexOrRef = ref;
                    }
                }
            }
        }
        out.flags = flags;
    }
    return batch;
}

void WasmRecGroupView::setRTTHash(uint32_t memberIndex, uint32_t hash) const
{
    static_cast<const WasmRecGroupViewState&>(*this).member(memberIndex).setHash(hash);
}

bool WasmRecGroupView::isConcreteSubRTT(uint64_t subIndex, uint64_t parentIndex) const
{
    return isSubtypeIndex(subIndex, parentIndex);
}

bool isInternalref(Type type)
{
    return JSCSwift::wasmIsInternalref(toWasmTypeDesc(type));
}

bool isSubtypeSlow(Type sub, Type parent)
{
    bool strictSub = isRefWithTypeIndex(sub) && isRefWithTypeIndex(parent) && isSubtypeIndex(sub.index(), parent.index());
    return JSCSwift::wasmIsSubtypeSlow(toWasmTypeDesc(sub), toWasmTypeDesc(parent), strictSub);
}

unsigned placeStructField(size_t fieldSize, unsigned& currentOffset, unsigned& gapPosition, unsigned& gapSize)
{
    WasmStructFieldLayout layout { currentOffset, gapPosition, gapSize };
    unsigned offset = JSCSwift::wasmPlaceStructField(static_cast<uint32_t>(fieldSize), layout);
    currentOffset = layout.currentOffset;
    gapPosition = layout.gapPosition;
    gapSize = layout.gapSize;
    return offset;
}

void BlockSignature::dump(PrintStream& out) const
{
    if (holdsRTT()) {
        rtt().dump(out);
        return;
    }
    if (!returnCount())
        out.print("() -> []"_s);
    else
        out.print("() -> ["_s, JSCSwift::wasmFormatStorageType(false, static_cast<int8_t>(returnType(0).kind())), "]"_s);
}

void StorageType::dump(PrintStream& out) const
{
    out.print(JSCSwift::wasmFormatStorageType(is<PackedType>(), is<PackedType>() ? static_cast<int8_t>(as<PackedType>()) : static_cast<int8_t>(as<Type>().kind())));
}

RefPtr<RTT> RTT::tryCreateFunction(bool isFinalType, RTTFunctionPayload&& payload)
{
    void* memory = Malloc::tryMalloc(allocationSize(std::max(1u, inlinedDisplaySize)));
    if (!memory)
        return nullptr;
    return adoptRef(new (NotNull, memory) RTT(RTTKind::Function, isFinalType, /*fieldCount*/ 0, WTF::move(payload)));
}

RefPtr<RTT> RTT::tryCreateFunction(const RTT& supertype, bool isFinalType, RTTFunctionPayload&& payload)
{
    unsigned allocationCount = std::max(supertype.displaySizeExcludingThis() + 2, inlinedDisplaySize);
    void* memory = Malloc::tryMalloc(allocationSize(allocationCount));
    if (!memory)
        return nullptr;
    return adoptRef(new (NotNull, memory) RTT(RTTKind::Function, supertype, isFinalType, /*fieldCount*/ 0, WTF::move(payload)));
}

RefPtr<RTT> RTT::tryCreateStruct(bool isFinalType, RTTStructPayload&& payload)
{
    StructFieldCount fieldCount = payload.fieldCount();
    void* memory = Malloc::tryMalloc(allocationSize(std::max(1u, inlinedDisplaySize)));
    if (!memory)
        return nullptr;
    return adoptRef(new (NotNull, memory) RTT(RTTKind::Struct, isFinalType, fieldCount, WTF::move(payload)));
}

RefPtr<RTT> RTT::tryCreateStruct(const RTT& supertype, bool isFinalType, RTTStructPayload&& payload)
{
    StructFieldCount fieldCount = payload.fieldCount();
    unsigned allocationCount = std::max(supertype.displaySizeExcludingThis() + 2, inlinedDisplaySize);
    void* memory = Malloc::tryMalloc(allocationSize(allocationCount));
    if (!memory)
        return nullptr;
    return adoptRef(new (NotNull, memory) RTT(RTTKind::Struct, supertype, isFinalType, fieldCount, WTF::move(payload)));
}

RefPtr<RTT> RTT::tryCreateArray(bool isFinalType, RTTArrayPayload&& payload)
{
    void* memory = Malloc::tryMalloc(allocationSize(std::max(1u, inlinedDisplaySize)));
    if (!memory)
        return nullptr;
    return adoptRef(new (NotNull, memory) RTT(RTTKind::Array, isFinalType, /*fieldCount*/ 0, WTF::move(payload)));
}

RefPtr<RTT> RTT::tryCreateArray(const RTT& supertype, bool isFinalType, RTTArrayPayload&& payload)
{
    unsigned allocationCount = std::max(supertype.displaySizeExcludingThis() + 2, inlinedDisplaySize);
    void* memory = Malloc::tryMalloc(allocationSize(allocationCount));
    if (!memory)
        return nullptr;
    return adoptRef(new (NotNull, memory) RTT(RTTKind::Array, supertype, isFinalType, /*fieldCount*/ 0, WTF::move(payload)));
}

bool RTT::isSubRTT(const RTT& parent) const
{
    if (this == &parent)
        return true;
    if (displaySizeExcludingThis() < parent.displaySizeExcludingThis())
        return false;
    return &parent == displayEntry(parent.displaySizeExcludingThis());
}

bool RTT::isStrictSubRTT(const RTT& parent) const
{
    if (displaySizeExcludingThis() <= parent.displaySizeExcludingThis())
        return false;
    return &parent == displayEntry(parent.displaySizeExcludingThis());
}

String RTT::toString() const
{
    return WTF::toString(*this);
}

RTT::~RTT() = default;

RTTGroup::~RTTGroup()
{
    // Null out each member's back-pointer so a member that outlives the
    // group via an external Ref reports canonicalGroup() == nullptr
    // (preventing a hash/equal false-positive if another group's address
    // were later reused). With today's tryCleanup this destructor fires
    // only for the duplicate-on-insert path where the members are about to
    // be destroyed too -- the null-out is defensive for future reclamation.
    for (auto& rtt : m_rtts)
        rtt->setCanonicalGroup(nullptr, 0);
}

void RTT::rewriteInternalRefs(std::span<const Ref<const RTT>> groupMembers) const
{
    visitChildrenRTT([&](TypeSlot& slot) {
        Type t = slot.type;
        if (!isRefWithTypeIndex(t))
            return;
        if (t.index() == invalidTypeIndex)
            return;
        if (!isPlaceholderRef(t.index()))
            return;
        ASSERT(!slot.rttAnchor);
        ProjectionIndex pi = decodeIntraGroupRef(t.index());
        RELEASE_ASSERT(pi < groupMembers.size());
        RefPtr<const RTT> canonical = groupMembers[pi].ptr();
        slot.type = Type { t.kind(), canonical->asTypeIndex() };
        slot.rttAnchor = WTF::move(canonical);
    });
}

bool RTT::isStructuralSubtypeOf(const RTT& superRTT) const
{
    WasmRecGroupViewState subView { *this };
    WasmRecGroupViewState superView { superRTT };
    constexpr uint8_t structuralSubtypeOp = 2;
    return JSCSwift::wasmCompareRTTViews(subView, superView, structuralSubtypeOp);
}

void RTT::clearReferencedRTTs()
{
    visitChildrenRTT([](TypeSlot& slot) {
        slot.rttAnchor = nullptr;
    });
}

void RTT::clearAllDisplayRefs()
{
    for (unsigned i = 0; i < (m_displaySizeExcludingThis + 1); ++i)
        at(i) = nullptr;
}

void RTT::setSelfDisplaySlot() const
{
    ASSERT(!at(m_displaySizeExcludingThis));
    const_cast<RTT*>(this)->at(m_displaySizeExcludingThis) = this;
}

void TypeInformation::breakCyclesForReclamation(const RTT& rtt)
{
    RTT& mutableRTT = const_cast<RTT&>(rtt);
    mutableRTT.clearAllDisplayRefs();
    mutableRTT.clearReferencedRTTs();
    rtt.setCanonicalGroup(nullptr, 0);
}

void RTT::dump(PrintStream& out) const
{
    WasmRecGroupViewState view { *this };
    out.print(JSCSwift::wasmFormatRTT(view));
}

const RTT& TypeInformation::signatureForJSException()
{
    return *singleton().m_Void_Externref;
}

TypeInformation::TypeInformation()
{
    // m_Void_Externref must be canonicalized so the JS-side WebAssembly.JSTag
    // (whose RTT is m_Void_Externref) matches a wasm module's imported
    // `(tag (param externref))` whose RTT comes from the canonical recgroup
    // table.
    lazyInitialize(m_Void_Externref, canonicalizeStandaloneRTTImpl(typeDefinitionForFunction({ }, { externrefType() })));
}

// Returns a Ref to an external (already-canonical) RTT referenced by this Type,
// or nullptr if the Type is not such a ref. Used to anchor RTT lifetimes from
// payloads that point at other RTTs (cycles allowed; see RTT comment).
RefPtr<const RTT> TypeInformation::extractExternalRTT(Type type)
{
    if (!isRefWithTypeIndex(type))
        return nullptr;
    if (type.index() == invalidTypeIndex)
        return nullptr;
    // Placeholder Projection refs are intra-recgroup; they get rewritten to
    // canonical RTT pointers later (rewriteInternalRefs), at which point we
    // anchor them. Skip here.
    if (isPlaceholderRef(type.index()))
        return nullptr;
    return std::bit_cast<const RTT*>(type.index());
}

RefPtr<const RTT> TypeInformation::tryCreateCandidateFunctionRTT(std::span<const Type> results, std::span<const Type> args, const RTT* supertype, bool isFinalType)
{
    bool hasRecursiveReference = false;
    bool argumentsOrResultsIncludeI64 = false;
    bool argumentsOrResultsIncludeV128 = false;
    bool argumentsOrResultsIncludeExnref = false;

    Vector<TypeSlot, 16> signatureBuffer(results.size() + args.size());
    for (unsigned i = 0; i < results.size(); ++i) {
        ASSERT(results[i] != Wasm::Types::Void);
        signatureBuffer[i] = TypeSlot { results[i], extractExternalRTT(results[i]) };
        hasRecursiveReference |= isRefWithRecursiveReference(results[i]);
        argumentsOrResultsIncludeI64 |= results[i].isI64();
        argumentsOrResultsIncludeV128 |= results[i].isV128();
        argumentsOrResultsIncludeExnref |= isExnref(results[i]);
    }
    for (unsigned i = 0; i < args.size(); ++i) {
        ASSERT(args[i] != Wasm::Types::Void);
        signatureBuffer[results.size() + i] = TypeSlot { args[i], extractExternalRTT(args[i]) };
        hasRecursiveReference |= isRefWithRecursiveReference(args[i]);
        argumentsOrResultsIncludeI64 |= args[i].isI64();
        argumentsOrResultsIncludeV128 |= args[i].isV128();
        argumentsOrResultsIncludeExnref |= isExnref(args[i]);
    }

    RTTFunctionPayload payload {
        static_cast<FunctionArgCount>(args.size()),
        static_cast<FunctionArgCount>(results.size()),
        signatureBuffer.span(),
        argumentsOrResultsIncludeI64,
        argumentsOrResultsIncludeV128,
        argumentsOrResultsIncludeExnref,
        hasRecursiveReference
    };
    return supertype ? RTT::tryCreateFunction(*supertype, isFinalType, WTF::move(payload)) : RTT::tryCreateFunction(isFinalType, WTF::move(payload));
}

Ref<const RTT> TypeInformation::typeDefinitionForFunction(const Vector<Type, 16>& results, const Vector<Type, 16>& args)
{
    auto rtt = tryCreateCandidateFunctionRTT(results.span(), args.span(), nullptr, true);
    RELEASE_ASSERT(rtt);
    return rtt.releaseNonNull();
}

Ref<const RTT> TypeInformation::rttForFunction(const Vector<Type, 16>& returnTypes, const Vector<Type, 16>& argumentTypes)
{
    // Canonicalize so RTT identity matches signatures minted later by parseType.
    // Used by JS API entry points (e.g., WebAssembly.Tag, WebAssembly.Function)
    // where two structurally-identical signatures must compare equal.
    return canonicalizeStandaloneRTT(typeDefinitionForFunction(returnTypes, argumentTypes));
}

RefPtr<const RTT> TypeInformation::tryCreateCandidateStructRTT(std::span<const FieldType> fields, const RTT* supertype, bool isFinalType)
{
    bool hasRefFieldTypes = false;
    bool hasRecursiveReference = false;
    unsigned currentFieldOffset = 0;
    unsigned gapPosition = 0;
    unsigned gapSize = 0;
    auto entries = FixedVector<StructFieldEntry>::createWithSizeFromGenerator(fields.size(), [&](size_t i) -> StructFieldEntry {
        const FieldType& fieldType = fields[i];
        hasRefFieldTypes |= isRefType(fieldType.type);
        hasRecursiveReference |= isRefWithRecursiveReference(fieldType.type);
        unsigned offset = placeStructField(typeSizeInBytes(fieldType.type), currentFieldOffset, gapPosition, gapSize);
        RefPtr<const RTT> anchor;
        if (fieldType.type.is<Type>())
            anchor = extractExternalRTT(fieldType.type.as<Type>());
        return StructFieldEntry { fieldType, offset, WTF::move(anchor) };
    });
    size_t instancePayloadSize = WTF::roundUpToMultipleOf<sizeof(uint64_t)>(currentFieldOffset);
    RTTStructPayload payload {
        WTF::move(entries),
        instancePayloadSize,
        hasRefFieldTypes,
        hasRecursiveReference,
    };
    return supertype ? RTT::tryCreateStruct(*supertype, isFinalType, WTF::move(payload)) : RTT::tryCreateStruct(isFinalType, WTF::move(payload));
}

Ref<const RTT> TypeInformation::typeDefinitionForStruct(const Vector<FieldType>& fields)
{
    auto rtt = tryCreateCandidateStructRTT(fields.span(), nullptr, true);
    RELEASE_ASSERT(rtt);
    return rtt.releaseNonNull();
}

RefPtr<const RTT> TypeInformation::tryCreateCandidateArrayRTT(FieldType elementType, const RTT* supertype, bool isFinalType)
{
    RefPtr<const RTT> anchor;
    if (elementType.type.is<Type>())
        anchor = extractExternalRTT(elementType.type.as<Type>());
    RTTArrayPayload payload {
        elementType,
        WTF::move(anchor),
        isRefWithRecursiveReference(elementType.type)
    };
    return supertype ? RTT::tryCreateArray(*supertype, isFinalType, WTF::move(payload)) : RTT::tryCreateArray(isFinalType, WTF::move(payload));
}

Ref<const RTT> TypeInformation::typeDefinitionForArray(FieldType elementType)
{
    auto rtt = tryCreateCandidateArrayRTT(elementType, nullptr, true);
    RELEASE_ASSERT(rtt);
    return rtt.releaseNonNull();
}

bool TypeInformation::isRefWithRecursiveReference(Type type)
{
    // External (canonical) Type::index values are RTT pointers; they never
    // name a placeholder. Parser-internal placeholder Projections are wrapped
    // in TypeIndex via placeholderRefIndex().
    return isRefWithTypeIndex(type) && isPlaceholderRef(type.index());
}

bool TypeInformation::isRefWithRecursiveReference(StorageType storageType)
{
    if (storageType.is<PackedType>())
        return false;
    return isRefWithRecursiveReference(storageType.as<Type>());
}

Ref<const RTT> TypeInformation::getCanonicalRTT(TypeIndex type)
{
    // External TypeIndex form: a direct RTT pointer. No lookup needed.
    return *std::bit_cast<const RTT*>(type);
}

// =====================================================================
// Isorecursive recursion-group canonicalization.
//
// Two recursion groups parsed from different modules should produce the SAME
// canonical RTT instances when their structures are equal. The hard case is
// recursive recgroups: each module's parser builds Projection objects to
// express intra-group references, but those Projections live at distinct
// addresses per module. So the per-member RTT payloads contain *different*
// Projection pointers across modules even when the recgroup is structurally
// identical.
//
// We canonicalize at the recgroup level using relative-index encoding for
// intra-group references in the structural payload (mirroring V8's
// CanonicalHashing/CanonicalEquality).
//
// A Type ref inside a member's payload is "internal" iff
// TypeInformation::get(type.index()) is a Projection whose recursionGroup ==
// the candidate's recursionGroup. In that case the ref is hashed/
// compared by the relative projection index. Otherwise the ref is "external"
// and is hashed/compared by the canonical RTT pointer obtained from
// TypeInformation::get(type.index()).rtt(). This way, modules that have
// already canonicalized their external dependencies (true once we walk
// recgroups in their declared order) produce the same key.
// =====================================================================
unsigned CanonicalRecursionGroupEntryHash::hash(const CanonicalRecursionGroupEntry& entry)
{
    if (unsigned hash = entry.group->hashMayBeEmpty())
        return hash;

    WasmRecGroupViewState view { entry.group.get() };
    unsigned h = JSCSwift::wasmHashRTT(view, false);
    entry.group->setHash(h);
    return h;
}

bool CanonicalRecursionGroupEntryHash::equal(const CanonicalRecursionGroupEntry& a, const CanonicalRecursionGroupEntry& b)
{
    WasmRecGroupViewState viewA { a.group.get() };
    WasmRecGroupViewState viewB { b.group.get() };
    constexpr uint8_t recGroupEqualOp = 0;
    return JSCSwift::wasmCompareRTTViews(viewA, viewB, recGroupEqualOp);
}

bool CanonicalRecursionGroupEntry::operator==(const CanonicalRecursionGroupEntry& other) const
{
    return CanonicalRecursionGroupEntryHash::equal(*this, other);
}

unsigned CanonicalSingletonEntryHash::hash(const CanonicalSingletonEntry& entry)
{
    WasmRecGroupViewState view { entry.rtt.get() };
    return JSCSwift::wasmHashRTT(view, true);
}

bool CanonicalSingletonEntryHash::equal(const CanonicalSingletonEntry& a, const CanonicalSingletonEntry& b)
{
    WasmRecGroupViewState viewA { a.rtt.get() };
    WasmRecGroupViewState viewB { b.rtt.get() };
    constexpr uint8_t singletonEqualOp = 1;
    return JSCSwift::wasmCompareRTTViews(viewA, viewB, singletonEqualOp);
}

bool CanonicalSingletonEntry::operator==(const CanonicalSingletonEntry& other) const
{
    return CanonicalSingletonEntryHash::equal(*this, other);
}

Vector<Ref<const RTT>> TypeInformation::canonicalizeRecursionGroup(Vector<Ref<const RTT>>&& candidateRTTs)
{
    TypeInformation& info = singleton();
    return info.canonicalizeRecursionGroupImpl(WTF::move(candidateRTTs));
}

Ref<const RTT> TypeInformation::canonicalizeSingleton(Ref<const RTT>&& candidate)
{
    TypeInformation& info = singleton();
    return info.canonicalizeSingletonImpl(WTF::move(candidate));
}

Vector<Ref<const RTT>> TypeInformation::canonicalizeRecursionGroupImpl(Vector<Ref<const RTT>>&& candidateRTTs)
{
    // A one-type group is a singleton, same as the shorthand form. The
    // recursion-group table is only groups of two or more.
    if (candidateRTTs.size() == 1) {
        Vector<Ref<const RTT>> canonicalRTTs;
        canonicalRTTs.append(canonicalizeSingletonImpl(candidateRTTs.takeLast()));
        return canonicalRTTs;
    }
    ASSERT(candidateRTTs.size() > 1);

    auto candidateGroup = RTTGroup::create(WTF::move(candidateRTTs));
    for (uint32_t i = 0; i < candidateGroup->size(); ++i) {
        auto& rtt = candidateGroup->at(i);
        // Resolve encoded intra-group refs to bare canonical RTT pointers.
        if (rtt.hasRecursiveReference())
            rtt.rewriteInternalRefs(candidateGroup->rtts().span());
        rtt.setSelfDisplaySlot();
        rtt.setCanonicalGroup(candidateGroup.ptr(), i);
    }

    Locker locker { m_lock };
    CanonicalRecursionGroupEntry candidate { candidateGroup.copyRef() };
    auto addResult = m_canonicalRecursionGroups.add(WTF::move(candidate));
    if (!addResult.isNewEntry) {
        for (const Ref<const RTT>& member : candidateGroup->rtts())
            breakCyclesForReclamation(member.get());
    }
    return addResult.iterator->group->rtts();
}

Ref<const RTT> TypeInformation::canonicalizeSingletonImpl(Ref<const RTT>&& candidate)
{
    // Rewrite self-ref placeholders to the candidate RTT so hash/equal can
    // detect self-refs by pointer identity.
    if (candidate->hasRecursiveReference()) {
        Vector<Ref<const RTT>, 1> groupMembers;
        groupMembers.append(candidate.copyRef());
        candidate->rewriteInternalRefs(groupMembers.span());
    }
    candidate->setSelfDisplaySlot();

    Locker locker { m_lock };
    CanonicalSingletonEntry entry { candidate.copyRef() };
    auto addResult = m_canonicalSingletonGroups.add(WTF::move(entry));
    if (!addResult.isNewEntry)
        breakCyclesForReclamation(candidate.get());
    return addResult.iterator->rtt.copyRef();
}

Ref<const RTT> TypeInformation::canonicalizeStandaloneRTT(Ref<const RTT>&& candidate)
{
    return singleton().canonicalizeStandaloneRTTImpl(WTF::move(candidate));
}

Ref<const RTT> TypeInformation::canonicalizeStandaloneRTTImpl(Ref<const RTT>&& candidate)
{
    ASSERT(!candidate->hasRecursiveReference());
    return canonicalizeSingletonImpl(WTF::move(candidate));
}

bool TypeInformation::isReferenceValueAssignable(JSValue refValue, bool allowNull, TypeIndex typeIndex)
{
    if (refValue.isNull())
        return allowNull;

    if (isAbstractTypeIndex(typeIndex)) {
        switch (typeIndexAsTypeKind(typeIndex)) {
        case TypeKind::Externref:
        case TypeKind::Anyref:
            // Casts to these types cannot fail as any value can be an externref/hostref.
            return true;
        case TypeKind::Funcref:
            return dynamicDowncast<WebAssemblyFunctionBase>(refValue);
        case TypeKind::Eqref:
            return (refValue.isInt32() && refValue.asInt32() <= maxI31ref && refValue.asInt32() >= minI31ref) || is<JSWebAssemblyArray>(refValue) || is<JSWebAssemblyStruct>(refValue);
        case TypeKind::Exnref:
            // Exnref and Noexnref are in a different heap hierarchy
            return dynamicDowncast<JSWebAssemblyException>(refValue);
        case TypeKind::Noexnref:
        case TypeKind::Noneref:
        case TypeKind::Nofuncref:
        case TypeKind::Noexternref:
            return false;
        case TypeKind::I31ref:
            return refValue.isInt32() && refValue.asInt32() <= maxI31ref && refValue.asInt32() >= minI31ref;
        case TypeKind::Arrayref:
            return dynamicDowncast<JSWebAssemblyArray>(refValue);
        case TypeKind::Structref:
            return dynamicDowncast<JSWebAssemblyStruct>(refValue);
        default:
            RELEASE_ASSERT_NOT_REACHED();
        }
        return false;
    }

    RefPtr rtt = TypeInformation::getCanonicalRTT(typeIndex);
    switch (rtt->kind()) {
    case RTTKind::Function: {
        WebAssemblyFunctionBase* funcRef = dynamicDowncast<WebAssemblyFunctionBase>(refValue);
        if (!funcRef)
            return false;
        return funcRef->rtt()->isSubRTT(*rtt);
    }
    case RTTKind::Array:
    case RTTKind::Struct: {
        auto* object = dynamicDowncast<WebAssemblyGCObjectBase>(refValue);
        if (!object)
            return false;
        return object->rtt().isSubRTT(*rtt);
    }
    }

    RELEASE_ASSERT_NOT_REACHED();
    return false;
}

static std::atomic<bool> s_typeCleanupRequested { false };

void TypeInformation::requestCleanup()
{
    s_typeCleanupRequested.store(true, std::memory_order_release);
}

void TypeInformation::cleanupIfRequested()
{
    if (!s_typeCleanupRequested.exchange(false, std::memory_order_acquire))
        return;
    tryCleanup();
}

void TypeInformation::tryCleanup()
{
    auto& info = singleton();
    Locker locker { info.m_lock };

    // Bacon-Rajan synchronous cycle collection. Snapshot -> trial-decrement
    // internal edges -> restore via BFS from roots -> sweep zeros.

    auto forEachCandidateGroup = [&](auto&& cb) {
        for (const auto& entry : info.m_canonicalRecursionGroups)
            cb(entry.group.get());
    };
    auto forEachCandidateRTT = [&](auto&& cb) {
        forEachCandidateGroup([&](auto& group) {
            for (const auto& rtt : group.rtts())
                cb(rtt.get());
        });
        for (const auto& entry : info.m_canonicalSingletonGroups)
            cb(entry.rtt.get());
    };

    // Phase 1: snapshot refCount() into scratch.
    forEachCandidateGroup([](const RTTGroup& group) {
        group.setVirtualRefCount(group.refCount());
    });
    forEachCandidateRTT([](const RTT& rtt) {
        rtt.setVirtualRefCount(rtt.refCount());
    });

    auto decRTT = [](const RTT* tgt) {
        if (!tgt)
            return;
        ASSERT(tgt->virtualRefCount() > 0);
        tgt->setVirtualRefCount(tgt->virtualRefCount() - 1);
    };
    auto decGroup = [](const RTTGroup* tgt) {
        if (!tgt)
            return;
        ASSERT(tgt->virtualRefCount() > 0);
        tgt->setVirtualRefCount(tgt->virtualRefCount() - 1);
    };

    auto decEdgesFromRTT = [&](const RTT& rtt) {
        decGroup(rtt.canonicalGroup());
        rtt.forEachPayloadRTTRef(decRTT);
        for (unsigned i = 0; i <= rtt.displaySizeExcludingThis(); ++i)
            decRTT(rtt.displayEntry(i));
    };

    // Phase 2: trial-decrement every internal structural edge.
    // Unlike original Bacon-Rajan, we do not need tri-color graph traversal since
    // all RTTs and groups are reachable from m_canonicalRecursionGroups and m_canonicalSingletonGroups.

    // Visit each group and RTT, perform trial-decrement for each edge.
    // This edge includes edges from m_canonicalRecursionGroups / m_canonicalSingletonGroups.
    for (const auto& entry : info.m_canonicalRecursionGroups) {
        const RTTGroup& group = entry.group.get();
        decGroup(&group);
        for (const auto& rtt : group.rtts()) {
            decRTT(rtt.ptr());
            decEdgesFromRTT(rtt.get());
        }
    }
    for (const auto& entry : info.m_canonicalSingletonGroups) {
        decRTT(entry.rtt.ptr());
        decEdgesFromRTT(entry.rtt.get());
    }

    // Phase 3: transitive-closure restore from any object still > 0.
    Vector<const RTT*, 16> rttWorklist;
    Vector<const RTTGroup*, 16> groupWorklist;

    // After trial-decrement, if group / RTT are still non-zero count,
    // this indicates that they are actually referenced outside of this registry.
    forEachCandidateRTT([&](const RTT& rtt) {
        if (rtt.virtualRefCount() > 0)
            rttWorklist.append(&rtt);
    });
    forEachCandidateGroup([&](const RTTGroup& group) {
        if (group.virtualRefCount() > 0)
            groupWorklist.append(&group);
    });

    // Then restore virtualRefCount non-zero which are reachable from the above really live RTTs and groups.
    auto incRTT = [&](const RTT* tgt) {
        if (!tgt)
            return;
        bool wasZero = !tgt->virtualRefCount();
        tgt->setVirtualRefCount(tgt->virtualRefCount() + 1);
        if (wasZero)
            rttWorklist.append(tgt);
    };
    auto incGroup = [&](const RTTGroup* tgt) {
        if (!tgt)
            return;
        bool wasZero = !tgt->virtualRefCount();
        tgt->setVirtualRefCount(tgt->virtualRefCount() + 1);
        if (wasZero)
            groupWorklist.append(tgt);
    };

    while (!rttWorklist.isEmpty() || !groupWorklist.isEmpty()) {
        while (!groupWorklist.isEmpty()) {
            const RTTGroup* group = groupWorklist.takeLast();
            for (const auto& rtt : group->rtts())
                incRTT(rtt.ptr());
        }
        while (!rttWorklist.isEmpty()) {
            const RTT* rtt = rttWorklist.takeLast();
            incGroup(rtt->canonicalGroup());
            rtt->forEachPayloadRTTRef(incRTT);
            for (unsigned i = 0; i <= rtt->displaySizeExcludingThis(); ++i)
                incRTT(rtt->displayEntry(i));
        }
    }

    // Phase 4: sweep objects whose virtualRefCount stayed 0.
    size_t groupsBeforeSweep = info.m_canonicalRecursionGroups.size();
    size_t singletonsBeforeSweep = info.m_canonicalSingletonGroups.size();
    info.m_canonicalRecursionGroups.removeIf([&](const CanonicalRecursionGroupEntry& entry) {
        const RTTGroup& group = entry.group.get();
        if (group.virtualRefCount() > 0)
            return false;
        // Clear intra-group display / payload / m_group refs so the natural
        // destructor cascade can drive each member's refcount to 0 once the
        // table entry drops.
        for (const auto& member : group.rtts())
            breakCyclesForReclamation(member.get());
        return true;
    });

    info.m_canonicalSingletonGroups.removeIf([&](const CanonicalSingletonEntry& entry) {
        if (entry.rtt->virtualRefCount() > 0)
            return false;
        breakCyclesForReclamation(entry.rtt.get());
        return true;
    });

    if (Options::verboseWasmTypeCleanup()) [[unlikely]] {
        size_t groupsAfter = info.m_canonicalRecursionGroups.size();
        size_t singletonsAfter = info.m_canonicalSingletonGroups.size();
        dataLogLn("[Wasm::TypeInformation::tryCleanup] groups scanned=", groupsBeforeSweep,
            " reclaimed=", groupsBeforeSweep - groupsAfter,
            " live=", groupsAfter,
            " | singletons scanned=", singletonsBeforeSweep,
            " reclaimed=", singletonsBeforeSweep - singletonsAfter,
            " live=", singletonsAfter);
    }
}

size_t TypeInformation::canonicalTypeCount()
{
    auto& info = singleton();
    Locker locker { info.m_lock };
    return info.m_canonicalRecursionGroups.size() + info.m_canonicalSingletonGroups.size();
}

NODELETE bool Type::definitelyIsCellOrNull() const
{
    return JSCSwift::wasmTypeDefinitelyIsCellOrNull(toWasmTypeDesc(*this));
}

bool Type::definitelyIsWasmGCObjectOrNull() const
{
    return JSCSwift::wasmTypeDefinitelyIsWasmGCObjectOrNull(toWasmTypeDesc(*this));
}

void Type::dump(PrintStream& out) const
{
    auto desc = toWasmTypeDesc(*this);
    if (desc.index != invalidTypeIndex && !desc.isAbstract && !desc.isProjection) {
        out.print(TypeInformation::getCanonicalRTT(desc.index).get());
        return;
    }
    out.print(JSCSwift::wasmFormatNonConcreteType(desc));
}

void RTT::ensureArgumINTBytecode(const CallInformation& callCC) const
{
    ASSERT(kind() == RTTKind::Function);

    constexpr static int NUM_ARGUMINT_GPRS = 8;
    constexpr static int NUM_ARGUMINT_FPRS = 8;

    ASSERT_UNUSED(NUM_ARGUMINT_GPRS, wasmCallingConvention().gprArgs.size() <= NUM_ARGUMINT_GPRS);
    ASSERT_UNUSED(NUM_ARGUMINT_FPRS, wasmCallingConvention().fprArgs.size() <= NUM_ARGUMINT_FPRS);

    m_argumINTBytecode.ensure([&] {
        auto numArgs = argumentCount();
        auto candidate = IPIntSharedBytecode::createWithSizeFromGenerator(numArgs + 1,
            [&](size_t index) -> uint8_t {
                if (index == numArgs)
                    return static_cast<uint8_t>(IPInt::ArgumINTBytecode::End);

                const ArgumentLocation& argLoc = callCC.params[index];
                const ValueLocation& loc = argLoc.location;

                if (loc.isGPR()) {
                    ASSERT_UNUSED(NUM_ARGUMINT_GPRS, GPRInfo::toArgumentIndex(loc.gpr()) < NUM_ARGUMINT_GPRS);
                    return static_cast<uint8_t>(IPInt::ArgumINTBytecode::ArgGPR) + GPRInfo::toArgumentIndex(loc.gpr());
                }

                if (loc.isFPR()) {
                    ASSERT_UNUSED(NUM_ARGUMINT_FPRS, FPRInfo::toArgumentIndex(loc.fpr()) < NUM_ARGUMINT_FPRS);
                    return static_cast<uint8_t>(IPInt::ArgumINTBytecode::ArgFPR) + FPRInfo::toArgumentIndex(loc.fpr());
                }

                RELEASE_ASSERT(loc.isStack());
                switch (argLoc.width) {
                case Width::Width64:
                    return static_cast<uint8_t>(IPInt::ArgumINTBytecode::Stack);
                case Width::Width128:
                    return static_cast<uint8_t>(IPInt::ArgumINTBytecode::StackVector);
                default:
                    RELEASE_ASSERT_NOT_REACHED("No argumINT bytecode for result width");
                }
            });

        ASSERT(candidate->size() == numArgs + 1u);
        ASSERT(candidate->last() == static_cast<uint8_t>(IPInt::ArgumINTBytecode::End));
        return candidate;
    });
}

void RTT::ensureUINTBytecode(const CallInformation& returnCC) const
{
    ASSERT(kind() == RTTKind::Function);

    // uINT: the interpreter smaller than mINT
    constexpr static int NUM_UINT_GPRS = 8;
    constexpr static int NUM_UINT_FPRS = 8;
    ASSERT_UNUSED(NUM_UINT_GPRS, wasmCallingConvention().gprArgs.size() <= NUM_UINT_GPRS);
    ASSERT_UNUSED(NUM_UINT_FPRS, wasmCallingConvention().fprArgs.size() <= NUM_UINT_FPRS);

    m_uINTBytecode.ensure([&] {
        // Offset past the last stack-typed return, in signature order.
        uint32_t topOfReturnStackFPOffset = 0;
        for (const auto& argLoc : returnCC.results) {
            if (argLoc.location.isStack())
                topOfReturnStackFPOffset = argLoc.location.offsetFromFP() + bytesForWidth(argLoc.width);
        }

        auto encode = [&](unsigned index) -> uint8_t {
            const ArgumentLocation& argLoc = returnCC.results[index];
            const ValueLocation& loc = argLoc.location;

            if (loc.isGPR()) {
                ASSERT_UNUSED(NUM_UINT_GPRS, GPRInfo::toArgumentIndex(loc.gpr()) < NUM_UINT_GPRS);
                return static_cast<uint8_t>(IPInt::UINTBytecode::RetGPR) + GPRInfo::toArgumentIndex(loc.gpr());
            }

            if (loc.isFPR()) {
                ASSERT_UNUSED(NUM_UINT_FPRS, FPRInfo::toArgumentIndex(loc.fpr()) < NUM_UINT_FPRS);
                return static_cast<uint8_t>(IPInt::UINTBytecode::RetFPR) + FPRInfo::toArgumentIndex(loc.fpr());
            }

            RELEASE_ASSERT(loc.isStack());
            switch (argLoc.width) {
            case Width::Width64:
                return static_cast<uint8_t>(IPInt::UINTBytecode::Stack);
            case Width::Width128:
                return static_cast<uint8_t>(IPInt::UINTBytecode::StackVector);
            default:
                RELEASE_ASSERT_NOT_REACHED("No uINT bytecode for result width");
            }
        };

        // Layout: [topOfReturnStackFPOffset : u32][encode(last)..encode(first)][End].
        // Results are consumed in reverse by the uINT dispatcher, so emit in reverse.
        unsigned size = returnCC.results.size();
        auto headerBytes = std::bit_cast<std::array<uint8_t, sizeof(uint32_t)>>(topOfReturnStackFPOffset);
        auto candidate = IPIntSharedBytecode::createWithSizeFromGenerator(sizeof(uint32_t) + size + 1,
            [&](size_t index) -> uint8_t {
                if (index < sizeof(uint32_t))
                    return headerBytes[index];
                size_t i = index - sizeof(uint32_t);
                if (i == size)
                    return static_cast<uint8_t>(IPInt::UINTBytecode::End);
                return encode(size - 1 - i);
            });

        ASSERT(candidate->size() == sizeof(uint32_t) + size + 1u);
        ASSERT(candidate->last() == static_cast<uint8_t>(IPInt::UINTBytecode::End));
        return candidate;
    });
}

template<bool isTailCall>
static Vector<uint8_t, 16> buildCallArgumentBytecode(const CallInformation& callConvention)
{
    constexpr static int NUM_MINT_CALL_GPRS = 8;
    constexpr static int NUM_MINT_CALL_FPRS = 8;
    ASSERT_UNUSED(NUM_MINT_CALL_GPRS, wasmCallingConvention().gprArgs.size() <= NUM_MINT_CALL_GPRS);
    ASSERT_UNUSED(NUM_MINT_CALL_FPRS, wasmCallingConvention().fprArgs.size() <= NUM_MINT_CALL_FPRS);

    auto toBytecodeUint8 = [](IPInt::CallArgumentBytecode bytecode) {
        constexpr uint8_t tailBytecodeOffset = static_cast<uint8_t>(IPInt::CallArgumentBytecode::TailCallArgDecSP) - static_cast<uint8_t>(IPInt::CallArgumentBytecode::CallArgDecSP);
        uint8_t bytecodeUint8 = static_cast<uint8_t>(bytecode);
        ASSERT(static_cast<uint8_t>(IPInt::CallArgumentBytecode::CallArgDecSP) <= bytecodeUint8
            && bytecodeUint8 <= static_cast<uint8_t>(IPInt::CallArgumentBytecode::CallArgDecSPStoreVector8));
        if constexpr (isTailCall)
            bytecodeUint8 += tailBytecodeOffset;
        return bytecodeUint8;
    };

    Vector<uint8_t, 16> results;
    results.append(static_cast<uint8_t>(isTailCall ? IPInt::CallArgumentBytecode::TailCall : IPInt::CallArgumentBytecode::Call));

    intptr_t spOffset = callConvention.headerIncludingThisSizeInBytes;
    auto isAligned16 = [&spOffset]() ALWAYS_INLINE_LAMBDA {
        return !(spOffset & 0xf);
    };

    ASSERT(isAligned16());
    results.appendUsingFunctor(callConvention.params.size(),
        [&](unsigned index) -> uint8_t {
            const ArgumentLocation& argLoc = callConvention.params[index];
            const ValueLocation& loc = argLoc.location;

            if (loc.isGPR()) {
                ASSERT_UNUSED(NUM_MINT_CALL_GPRS, GPRInfo::toArgumentIndex(loc.gpr()) < NUM_MINT_CALL_GPRS);
                return static_cast<uint8_t>(IPInt::CallArgumentBytecode::ArgumentGPR) + GPRInfo::toArgumentIndex(loc.gpr());
            }

            if (loc.isFPR()) {
                ASSERT_UNUSED(NUM_MINT_CALL_FPRS, FPRInfo::toArgumentIndex(loc.fpr()) < NUM_MINT_CALL_FPRS);
                return static_cast<uint8_t>(IPInt::CallArgumentBytecode::ArgumentFPR) + FPRInfo::toArgumentIndex(loc.fpr());
            }
            RELEASE_ASSERT(loc.isStackArgument());
            ASSERT(loc.offsetFromSP() == spOffset);
            IPInt::CallArgumentBytecode bytecode;
            switch (argLoc.width) {
            case Width64:
                bytecode = isAligned16() ? IPInt::CallArgumentBytecode::CallArgStore0 : IPInt::CallArgumentBytecode::CallArgDecSPStore8;
                spOffset += 8;
                break;
            case Width128:
                bytecode = isAligned16() ? IPInt::CallArgumentBytecode::CallArgDecSPStoreVector0 : IPInt::CallArgumentBytecode::CallArgDecSPStoreVector8;
                spOffset += 16;
                break;
            default:
                RELEASE_ASSERT_NOT_REACHED("No bytecode for stack argument location width");
            }
            return toBytecodeUint8(bytecode);
        });

    if (!isAligned16()) {
        spOffset += 8;
        results.append(toBytecodeUint8(IPInt::CallArgumentBytecode::CallArgDecSP));
    }
    intptr_t frameSize = roundUpToMultipleOf<stackAlignmentBytes()>(callConvention.headerAndArgumentStackSizeInBytes);
    ASSERT(frameSize >= spOffset);
    ASSERT(isAligned16());
    for (; spOffset < frameSize; spOffset += 16)
        results.append(toBytecodeUint8(IPInt::CallArgumentBytecode::CallArgDecSP));
    ASSERT(spOffset == frameSize);

    results.reverse();
    return results;
}

static intptr_t buildCallResultBytecode(Vector<uint8_t, 16>& results, const CallInformation& callConvention)
{
    constexpr static int NUM_MINT_RET_GPRS = 8;
    constexpr static int NUM_MINT_RET_FPRS = 8;
    ASSERT_UNUSED(NUM_MINT_RET_GPRS, wasmCallingConvention().gprArgs.size() <= NUM_MINT_RET_GPRS);
    ASSERT_UNUSED(NUM_MINT_RET_FPRS, wasmCallingConvention().fprArgs.size() <= NUM_MINT_RET_FPRS);

    intptr_t firstStackResultSPOffset = 0;
    bool hasSeenStackResult = false;
    intptr_t spOffset = 0;

    results.appendUsingFunctor(callConvention.results.size(),
        [&](unsigned index) -> uint8_t {
            const ArgumentLocation& argLoc = callConvention.results[index];
            const ValueLocation& loc = argLoc.location;

            if (loc.isGPR()) {
                ASSERT_UNUSED(NUM_MINT_RET_GPRS, GPRInfo::toArgumentIndex(loc.gpr()) < NUM_MINT_RET_GPRS);
                return static_cast<uint8_t>(IPInt::CallResultBytecode::ResultGPR) + GPRInfo::toArgumentIndex(loc.gpr());
            }

            if (loc.isFPR()) {
                ASSERT_UNUSED(NUM_MINT_RET_FPRS, FPRInfo::toArgumentIndex(loc.fpr()) < NUM_MINT_RET_FPRS);
                return static_cast<uint8_t>(IPInt::CallResultBytecode::ResultFPR) + FPRInfo::toArgumentIndex(loc.fpr());
            }
            RELEASE_ASSERT(loc.isStackArgument());

            if (!hasSeenStackResult) {
                hasSeenStackResult = true;
                spOffset = loc.offsetFromSP();
                firstStackResultSPOffset = spOffset;
            }
            ASSERT(loc.offsetFromSP() == spOffset);
            switch (argLoc.width) {
            case Width::Width64:
                spOffset += 8;
                return static_cast<uint8_t>(IPInt::CallResultBytecode::ResultStack);
            case Width::Width128:
                spOffset += 16;
                return static_cast<uint8_t>(IPInt::CallResultBytecode::ResultStackVector);
            default:
                ASSERT_NOT_REACHED("No bytecode for stack result location width");
                return 0;
            }
        });
    results.append(static_cast<uint8_t>(IPInt::CallResultBytecode::End));
    return firstStackResultSPOffset;
}

void RTT::ensureCallBytecode() const
{
    ASSERT(kind() == RTTKind::Function);

    m_callBytecode.ensure([&] {
        // Build [arg bytecode][Call][CallReturnMetadata][result bytecode][End] -- the same
        // layout the generator used to emit inline into m_metadata. MC walks the whole
        // thing during one call: arg dispatch leaves MC at CallReturnMetadata (inside the
        // buffer), and ret dispatch continues from there.
        auto callConvention = wasmCallingConvention().callInformationFor(*this, CallRole::Caller);
        Vector<uint8_t, 16> bytes = buildCallArgumentBytecode</* isTailCall */ false>(callConvention);

        Checked<uint32_t> frameSize = WTF::roundUpToMultipleOf<stackAlignmentBytes()>(callConvention.headerAndArgumentStackSizeInBytes);
        IPInt::CallReturnMetadata returnMeta {
            .stackFrameSize = frameSize,
            .firstStackResultSPOffset = 0,
        };

        Vector<uint8_t, 16> resultBytes;
        Checked<uint32_t> firstStackResultSPOffset = buildCallResultBytecode(resultBytes, callConvention);
        returnMeta.firstStackResultSPOffset = firstStackResultSPOffset;

        auto toSpan = [&](auto& value) {
            auto start = std::bit_cast<const uint8_t*>(&value);
            return std::span { start, start + sizeof(value) };
        };
        bytes.append(toSpan(returnMeta));
        bytes.append(resultBytes.span());

        return IPIntSharedBytecode::createFromVector(WTF::move(bytes));
    });
}

void RTT::ensureTailCallBytecode() const
{
    ASSERT(kind() == RTTKind::Function);

    m_tailCallBytecode.ensure([&] {
        // [arg bytecode][TailCall terminator][stackArgumentsAndResultsInBytes (u32)].
        // The trailing u32 is read by .ipint_perform_tail_call via `loadi [MC]`
        // after mINT dispatch hits TailCall, so MC naturally lands on it.
        auto callConvention = wasmCallingConvention().callInformationFor(*this, CallRole::Caller);
        auto bytes = buildCallArgumentBytecode</* isTailCall */ true>(callConvention);

        uint32_t stackArgumentsAndResultsInBytes = roundUpToMultipleOf<stackAlignmentBytes()>(callConvention.headerAndArgumentStackSizeInBytes) - callConvention.headerIncludingThisSizeInBytes;
        ASSERT(!(stackArgumentsAndResultsInBytes % 16));
        bytes.append(std::span { std::bit_cast<const uint8_t*>(&stackArgumentsAndResultsInBytes), sizeof(stackArgumentsAndResultsInBytes) });

        return IPIntSharedBytecode::createFromVector(WTF::move(bytes));
    });
}

} } // namespace JSC::Wasm

namespace WTF {

void printInternal(PrintStream& out, JSC::Wasm::TableElementType type)
{
    out.print(JSCSwift::wasmTableElementTypeName(static_cast<uint8_t>(type)));
}

} // namespace WTF

WTF_ALLOW_UNSAFE_BUFFER_USAGE_END

#endif // ENABLE(WEBASSEMBLY)
