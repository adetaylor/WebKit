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

#pragma once

#include <WebCore/CSSPropertyConsumerSwiftTypes.h>
#include <WebCore/CSSSelectorDOMAccessors.h>
#include <WebCore/CSSSelectorList.h>
#include <WebCore/CompiledSelector.h>
#include <WebCore/ContainerQuery.h>
#include <WebCore/Element.h>
#include <WebCore/GenericMediaQueryTypes.h>
#include <WebCore/MediaQuery.h>
#include <WebCore/StyleRule.h>
#include <WebCore/StyleScopeOrdinal.h>
#include <bit>
#include <span>
#include <type_traits>
#include <wtf/Assertions.h>
#include <wtf/Noncopyable.h>
#include <wtf/SwiftBridging.h>
#include <wtf/Vector.h>
#include <wtf/text/AtomString.h>
#include <wtf/text/StringBuilder.h>

namespace WebCore {

// FIXME: Move these declarations to Swift when Element, Document, and StyleResolver move to Swift.

using CSSSelectorUInt8Span = std::span<const uint8_t>;
using CSSSelectorMutableUInt8Span = std::span<uint8_t>;
using CSSSelectorUInt32Span = std::span<const uint32_t>;

bool cssSelectorMatchesTestPredicate(const Element&, uint8_t predicateId);

uint32_t elementSelectorQueryUInt32(const Element&, uint8_t kind, const AtomString& arg);
AtomString elementSelectorQueryAtom(const Element&, uint8_t kind, uint32_t index, const AtomString& arg);
AtomString cssSwiftActiveAtom(uint8_t kind, uint32_t index);
uint32_t cssSwiftFillActiveClassKeys(uint8_t kind, [[clang::noescape]] std::span<uint64_t> out);

// Non-relocatable empty base for stack facades passed inout from C++ entry points into @_expose(Cxx) Swift functions.
class SWIFT_NONSENDABLE CSSSelectorSwiftFacade {
public:
    WTF_MAKE_NONCOPYABLE(CSSSelectorSwiftFacade);
    [[noreturn]] CSSSelectorSwiftFacade(CSSSelectorSwiftFacade&&) { RELEASE_ASSERT_NOT_REACHED(); }
    ~CSSSelectorSwiftFacade() { }
protected: CSSSelectorSwiftFacade() = default;
};

struct SWIFT_NONSENDABLE SelectorCheckingFacade : CSSSelectorSwiftFacade {
    uint64_t checkOp(ElementCursor, ElementCursor, const CSSSelectorListStorage*, uint32_t arg, uint8_t op, const AtomString&);
    void recordStyleRelation(ElementCursor, uint8_t kind, uint32_t value);
    int8_t runHasArgumentFast(ElementCursor element, ElementCursor scopeRoot, const CSSSelectorListStorage& sublist, uint32_t subStart, uint32_t subEnd, uint64_t packedFlags);
    AtomString requestedPseudoName() const;
protected: SelectorCheckingFacade() = default;
};

struct CSSStringBuilderState;

struct SWIFT_NONSENDABLE CSSStringBuilderFacade : CSSSelectorSwiftFacade, CSSParserSwiftTokenReader<CSSStringBuilderState> {
    void appendOutput(uint64_t packed, const AtomString&);
    void appendASCII(uint64_t packed);
    void appendCompiledOp(const MQ::CompiledQueryOp&);
    WTF::String queryStep(uint64_t packedMeta, uint32_t totalCount, const AtomString& nameOrType);
    WTF::AtomString tokenRangeAtom(uint32_t start, uint32_t end, uint8_t mode) const;
protected: CSSStringBuilderFacade() = default;
};

struct SWIFT_NONSENDABLE CSSStringBuilderState final : CSSStringBuilderFacade {
    CSSStringBuilderState(StringBuilder* externalBuilder = nullptr, String inputText = { }, MQ::MediaQueryList* mqList = nullptr, CQ::ContainerQuery* cqList = nullptr, uint8_t mode = 0, std::span<const CSSParserToken> tokens = { })
        : tokens(tokens), builder(externalBuilder ? *externalBuilder : ownedBuilder), inputText(WTF::move(inputText)), mqList(mqList), cqList(cqList), mode(mode) { }
    const std::span<const CSSParserToken> tokens;
    StringBuilder ownedBuilder;
    StringBuilder& builder;
    Vector<MQ::CompiledQueryOp> pendingCompiledOps;
    String inputText;
    MQ::MediaQueryList* mqList { nullptr };
    CQ::ContainerQuery* cqList { nullptr };
    uint8_t mode { 0 };
    WTF_FORBID_HEAP_ALLOCATION;
};

namespace Style {

class ElementRuleCollector;
class RuleSet;

struct CollectorMatchedRuleEntry {
    uint32_t ruleSetSlot;
    uint32_t styleRuleToken;
    uint32_t rulePosition;
    uint32_t specificity;
    uint32_t scopingRootDistance;
    int8_t styleScopeOrdinal;
    uint16_t cascadeLayerPriority;
    uint8_t linkMatchType;
    uint8_t propertyAllowlist;
    bool isStartingStyle;
};
static_assert(sizeof(CollectorMatchedRuleEntry) == 28 && std::is_trivially_copyable_v<CollectorMatchedRuleEntry>);

#if ENABLE(CSS_SELECTOR_JIT)
unsigned callSimpleSelectorChecker(CompiledSelector&, const Element&, unsigned& specificity) SWIFT_UNAVAILABLE_IN_SWIFT;
#endif

struct SWIFT_NONSENDABLE ElementRuleCollectorFacade : CSSSelectorSwiftFacade {
    const Element* targetElement(bool implicitScopeRoot = false);
    ALWAYS_INLINE bool acquireRuleSetForVisit(ElementCursor scopeCursor, uint8_t kind, uint8_t sub, uint8_t bucketMode, uint64_t& outSlotAndMeta);
    [[clang::noinline]] bool acquireRuleSetForVisitSlow(ElementCursor scopeCursor, uint8_t kind, uint8_t sub, uint8_t bucketMode, uint64_t& outSlotAndMeta) SWIFT_UNAVAILABLE_IN_SWIFT;
    uint64_t evalOrCheck(uint8_t op, const Element* scopeRoot, uint32_t arg0, uint32_t arg1, uint64_t arg2);
    ALWAYS_INLINE uint64_t disabledWord(uint32_t wordIndex) const;
    ALWAYS_INLINE uint64_t checkRuleFast(uint32_t styleRuleToken, uint32_t baseSelIdx, int8_t scopeOrdinal);
#if ENABLE(CSS_SELECTOR_JIT)
    [[clang::noinline]] uint64_t checkRuleFastSlow(const StyleRule&, CompiledSelector*, uint32_t baseSelIdx, int8_t scopeOrdinal) SWIFT_UNAVAILABLE_IN_SWIFT;
#else
    [[clang::noinline]] uint64_t checkRuleFastSlow(const StyleRule&, uint32_t baseSelIdx, int8_t scopeOrdinal) SWIFT_UNAVAILABLE_IN_SWIFT;
#endif
    ALWAYS_INLINE void commitStep(uint8_t op, uint32_t ruleSetSlot, uint32_t arg0, uint32_t arg1, int32_t arg2);
    void commitStepSlow(uint8_t op, const RuleSet*, uint32_t arg0, uint32_t arg1, int32_t arg2) SWIFT_UNAVAILABLE_IN_SWIFT;
    void commitMatchedRulesBatch([[clang::noescape]] std::span<const CollectorMatchedRuleEntry> entries, uint8_t origin);
    ALWAYS_INLINE uint64_t elementAtomKey(uint8_t kind) const;
    ALWAYS_INLINE uint32_t fillElementClassKeys([[clang::noescape]] CSSSelectorMutableUInt64Span out) const;
    ALWAYS_INLINE uint32_t fillElementAttrKeys([[clang::noescape]] CSSSelectorMutableUInt64Span out, bool lowercase) const;
    ALWAYS_INLINE bool elementIsRoot() const;
    ALWAYS_INLINE ElementCursor elementCursor();
    AtomString requestedPseudoName() const;
    uint64_t collectorMatchOp(ElementCursor, ElementCursor, const CSSSelectorListStorage*, uint32_t arg, uint8_t op, const AtomString&);
    void recordStyleRelation(ElementCursor, uint8_t kind, uint32_t value);
    int8_t runHasArgumentFast(ElementCursor element, ElementCursor scopeRoot, const CSSSelectorListStorage& sublist, uint32_t subStart, uint32_t subEnd, uint64_t packedFlags);
protected: ElementRuleCollectorFacade() = default;
};

struct SWIFT_UNAVAILABLE_IN_SWIFT DirectRuleSetSlot {
    const RuleSet* ruleSet { nullptr };
    std::span<const Ref<const StyleRule>> styleRules { };
    std::span<const uint64_t> disabledWords { };
    uint64_t meta { 0 };
};

// Non-Swift-visible hot state base so ElementRuleCollectorFacade stays empty (0 unsafe in Swift)
// while ClangImporter can inline checkRuleFast / disabledWord / commitStep / acquireRuleSetForVisit / element key accessors into Swift callers.
struct SWIFT_UNAVAILABLE_IN_SWIFT ElementRuleCollectorHotState : ElementRuleCollectorFacade {
    ElementRuleCollector& collector;
    const Element& elementRef;
    const RuleSet* activeRuleSet { nullptr };
    std::span<const Ref<const StyleRule>> activeStyleRules { };
    std::span<const uint64_t> activeDisabledWords { };
    std::array<const RuleSet*, 8> visitedInline;
    uint32_t visitedCount { 0 };
    Vector<const RuleSet*> visitedOverflow;
    std::array<DirectRuleSetSlot, 3> directSlots; // 0: UA default, 1: UA MQ, 2: Author (only ruleSet pointers zeroed)
    std::optional<ElementCursorScope> cursorScope;
    ElementCursor cachedCursor { };
    bool jitEnabled { false }, isQuirksMode { false }, hasPseudoElementRequest { false };

    ALWAYS_INLINE const RuleSet* visitedRuleSetAt(uint32_t idx) const
    {
        if (idx < 8) [[likely]]
            return idx < visitedCount ? visitedInline[idx] : nullptr;
        uint32_t ov = idx - 8;
        return ov < visitedOverflow.size() ? visitedOverflow[ov] : nullptr;
    }

    ALWAYS_INLINE uint32_t appendVisitedRuleSet(const RuleSet* rs)
    {
        uint32_t slot = visitedCount;
        if (slot < 8) [[likely]] {
            visitedInline[slot] = rs;
            visitedCount = slot + 1;
            return slot;
        }
        visitedOverflow.append(rs);
        visitedCount = slot + 1;
        return slot;
    }
protected:
    ElementRuleCollectorHotState(ElementRuleCollector& collector, const Element& elementRef, bool hasPseudoElementRequest)
        : collector(collector), elementRef(elementRef), hasPseudoElementRequest(hasPseudoElementRequest)
    {
        directSlots[0].ruleSet = nullptr;
        directSlots[1].ruleSet = nullptr;
        directSlots[2].ruleSet = nullptr;
    }
};

ALWAYS_INLINE bool ElementRuleCollectorFacade::acquireRuleSetForVisit(ElementCursor scopeCursor, uint8_t kind, uint8_t sub, uint8_t bucketMode, uint64_t& outSlotAndMeta)
{
    if (!kind && !bucketMode && (sub == 5 || !sub || sub == 2)) [[likely]] {
        auto& state = static_cast<ElementRuleCollectorHotState&>(*this);
        const auto& d = state.directSlots[sub == 5 ? 2u : (!sub ? 0u : 1u)];
        if (!d.ruleSet)
            return false;
        uint32_t slot;
        if (d.ruleSet == state.activeRuleSet && state.visitedCount > 0) [[unlikely]]
            slot = state.visitedCount - 1;
        else {
            state.activeRuleSet = d.ruleSet;
            state.activeStyleRules = d.styleRules;
            state.activeDisabledWords = d.disabledWords;
            slot = state.appendVisitedRuleSet(d.ruleSet);
        }
        outSlotAndMeta = static_cast<uint64_t>(slot) | d.meta;
        return true;
    }
    return acquireRuleSetForVisitSlow(scopeCursor, kind, sub, bucketMode, outSlotAndMeta);
}

ALWAYS_INLINE uint64_t ElementRuleCollectorFacade::elementAtomKey(uint8_t kind) const
{
    const Element& el = static_cast<const ElementRuleCollectorHotState&>(*this).elementRef;
    if (!kind)
        return el.hasID() ? std::bit_cast<uintptr_t>(el.idForStyleResolution().impl()) : 0ull;
    if (kind == 2)
        return std::bit_cast<uintptr_t>(el.localNameLowercase().impl());
    if (kind == 3)
        return std::bit_cast<uintptr_t>(el.localName().impl());
    if (kind == 4)
        return std::bit_cast<uintptr_t>(el.attributeWithoutSynchronization(HTMLNames::useragentpartAttr).impl());
    return 0ull;
}

ALWAYS_INLINE uint32_t ElementRuleCollectorFacade::fillElementClassKeys([[clang::noescape]] CSSSelectorMutableUInt64Span out) const
{
    const Element& el = static_cast<const ElementRuleCollectorHotState&>(*this).elementRef;
    if (!el.hasClass())
        return 0;
    const auto& names = el.elementData()->classNames();
    uint32_t total = static_cast<uint32_t>(names.size());
    for (uint32_t i = 0, limit = static_cast<uint32_t>(std::min<size_t>(total, out.size())); i < limit; ++i)
        out[i] = std::bit_cast<uintptr_t>(names[i].impl());
    return total;
}

ALWAYS_INLINE uint32_t ElementRuleCollectorFacade::fillElementAttrKeys([[clang::noescape]] CSSSelectorMutableUInt64Span out, bool lowercase) const
{
    const Element& el = static_cast<const ElementRuleCollectorHotState&>(*this).elementRef;
    uint32_t total = el.hasAttributesWithoutUpdate() ? el.attributeCount() : 0;
    for (uint32_t i = 0, limit = static_cast<uint32_t>(std::min<size_t>(total, out.size())); i < limit; ++i)
        out[i] = std::bit_cast<uintptr_t>((lowercase ? el.attributeAt(i).localNameLowercase() : el.attributeAt(i).localName()).impl());
    return total;
}

ALWAYS_INLINE bool ElementRuleCollectorFacade::elementIsRoot() const
{
    const Element& el = static_cast<const ElementRuleCollectorHotState&>(*this).elementRef;
    return &el == el.document().documentElement();
}

ALWAYS_INLINE ElementCursor ElementRuleCollectorFacade::elementCursor()
{
    auto& state = static_cast<ElementRuleCollectorHotState&>(*this);
    if (state.cachedCursor.isNull()) [[unlikely]] {
        if (!state.cursorScope)
            state.cursorScope.emplace();
        state.cachedCursor = makeElementCursor(state.elementRef);
    }
    return state.cachedCursor;
}

ALWAYS_INLINE uint64_t ElementRuleCollectorFacade::disabledWord(uint32_t wordIndex) const
{
    const auto& state = static_cast<const ElementRuleCollectorHotState&>(*this);
    return wordIndex < state.activeDisabledWords.size() ? state.activeDisabledWords[wordIndex] : 0ull;
}

ALWAYS_INLINE uint64_t ElementRuleCollectorFacade::checkRuleFast(uint32_t styleRuleToken, uint32_t baseSelIdx, int8_t scopeOrdinal)
{
    auto& state = static_cast<ElementRuleCollectorHotState&>(*this);
    if (!styleRuleToken || styleRuleToken > state.activeStyleRules.size()) [[unlikely]]
        return 0;
    const StyleRule& styleRule = state.activeStyleRules[styleRuleToken - 1].get();
#if ENABLE(CSS_SELECTOR_JIT)
    if (state.jitEnabled && static_cast<ScopeOrdinal>(scopeOrdinal) != ScopeOrdinal::Shadow) [[likely]] {
        auto* compiled = styleRule.compiledSelectorIfExists((baseSelIdx >> 16) & 0x3FFFu);
        if (compiled && compiled->status == SelectorCompilationStatus::SimpleSelectorChecker) [[likely]] {
            compiled->wasUsed();
            unsigned spec = 0;
            unsigned matched = callSimpleSelectorChecker(*compiled, state.elementRef, spec);
            return matched ? ((1ull << 62) | (1ull << 61) | (spec & 0x3FFF'FFFFull)) : 0ull;
        }
        return checkRuleFastSlow(styleRule, compiled, baseSelIdx, scopeOrdinal);
    }
#endif
    if (!state.isQuirksMode && !state.hasPseudoElementRequest && !(baseSelIdx & 0x8000'0000u) && styleRule.selectorList().storage()) {
        if (int8_t fast = elementMatchesRightmostCompoundFast(state.elementRef, *styleRule.selectorList().storage(), false, baseSelIdx & 0xFFFFu, nullptr, scopeOrdinal); fast >= 0)
            return fast ? (1ull << 62) : 0ull;
    }
    return UINT64_MAX;
}

ALWAYS_INLINE void ElementRuleCollectorFacade::commitStep(uint8_t op, uint32_t ruleSetSlot, uint32_t arg0, uint32_t arg1, int32_t arg2)
{
    auto& state = static_cast<ElementRuleCollectorHotState&>(*this);
    const RuleSet* rs = (op == 3) ? state.visitedRuleSetAt(ruleSetSlot) : nullptr;
    commitStepSlow(op, rs, arg0, arg1, arg2);
}

void styleInvalidationElementMutate(Element&, uint8_t op, uint32_t count);
Element* styleInvalidationSlotElementAt(const Element&, uint32_t index);
int8_t styleInvalidationTryJITOrHas(ElementCursor element, ElementCursor scopeRoot, const CSSSelectorListStorage& storage, uint32_t startIndex, uint32_t endIndex, uint8_t mode);

struct SWIFT_NONSENDABLE QueryEvaluationFacade : CSSSelectorSwiftFacade {
    double metricAt(uint8_t index);
    WTF::String stringAt(uint8_t index);
    uint64_t extraFlags(uint8_t mode = 0);
    uint64_t extendedFlags(uint32_t neededMask);
    uint8_t lookupCustomPropertyOrSubquery(uint8_t op, const AtomString& name, const AtomString& expr);
    uint8_t lookupCustomPropertyBytes(uint8_t op, [[clang::noescape]] CSSSelectorUInt8Span nameBytes, [[clang::noescape]] CSSSelectorUInt8Span exprBytes);
protected: QueryEvaluationFacade() = default;
};

} // namespace Style

template<typename Facade> constexpr bool isCSSSelectorSwiftFacade = std::is_empty_v<Facade> && !std::is_polymorphic_v<Facade> && !std::is_default_constructible_v<Facade> && !std::is_copy_constructible_v<Facade> && !std::is_copy_assignable_v<Facade> && !std::is_move_assignable_v<Facade> && std::is_move_constructible_v<Facade> && !std::is_trivially_destructible_v<Facade>;

} // namespace WebCore
