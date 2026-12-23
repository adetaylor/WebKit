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

// Inline JSONParseState and hot JSONParseSink definitions shared between LiteralParserSwiftFacade.cpp and
// LiteralParserSwift.swift (via LiteralParserSwiftBoundary), so the Swift Clang importer inlines per-token sink
// operations directly into the specialized Swift parser loops.

#pragma once

#include "JSArray.h"
#include "JSCInlines.h"
#include "JSONCacheInlines.h"
#include "LiteralParser.h"
#include "ObjectConstructor.h"
#include <array>
#include <optional>
#include <type_traits>
#include <utility>
#include <wtf/FastFloat.h>
#include <wtf/ForbidHeapAllocation.h>
#include <wtf/Range.h>
#include <wtf/SIMDHelpers.h>

namespace JSC {

enum class JSONParseFrameKind : uint8_t { None, Array, Object, ObjectWithName };

// The sink's characters are Swift's: 8-bit characters are uint8_t there (LiteralParserSwiftTypes.h), and
// Latin1Character here, which is a struct of one byte.
template<typename CharType> using SinkCharacter = std::conditional_t<std::is_same_v<CharType, Latin1Character>, uint8_t, CharType>;
template<typename SinkCharType> using StateCharacter = std::conditional_t<std::is_same_v<SinkCharType, uint8_t>, Latin1Character, SinkCharType>;

template<typename CharType> ALWAYS_INLINE std::span<const SinkCharacter<CharType>> sinkCharacters(std::span<const CharType> characters LIFETIME_BOUND)
{
    if constexpr (std::is_same_v<CharType, Latin1Character>)
        return byteCast<uint8_t>(characters);
    else
        return characters;
}

template<typename SinkCharType> ALWAYS_INLINE std::span<const StateCharacter<SinkCharType>> stateCharacters(std::span<const SinkCharType> characters LIFETIME_BOUND)
{
    if constexpr (std::is_same_v<SinkCharType, uint8_t>)
        return byteCast<Latin1Character>(characters);
    else
        return characters;
}

// Every value the parse makes, on the stack of the entry point, so the collector finds each one. The innermost
// container is `top`, a member, so its Structures stay on the stack too. The 32 frames around it are in
// `savedFrames`, also a member; frames beyond those, and every frame of a parse that records source ranges, are in
// `frames`, with their cells in `frameCells`. A sink for one mode parses only that mode.
template<typename CharType, JSONParseSinkMode sinkMode>
struct JSONParseState final : public JSONParseSink<SinkCharacter<CharType>, sinkMode> {
    WTF_FORBID_HEAP_ALLOCATION;
public:
    template<unsigned = 0>
    struct EmptyField { };

    // Trivially copyable and destructible so fast-path container pushes/pops emit no refcount or destructor calls.
    // Uncached property Identifiers (kind == ObjectWithName) live in pendingPropertyNames in LIFO order.
    struct Frame {
        JSObject* container { nullptr };
        StructureID structureID { };
        StructureID propertyStructureID { };
        PropertyOffset propertyOffset { 0 };
        unsigned elementStackBase { 0 };
        JSONParseFrameKind kind { JSONParseFrameKind::None };
        uint8_t structureNameIndex { 0 };
    };

    struct SavedFrame {
        SavedFrame() { }
        JSObject* container;
        Structure* propertyStructure;
        StructureID structureID;
        PropertyOffset propertyOffset;
        unsigned elementStackBase;
        JSONParseFrameKind kind;
        uint8_t structureNameIndex;
    };

    JSONParseState(JSGlobalObject*, CodeBlock* nullOrCodeBlock, ParserMode, bool iterative, std::span<const CharType> input, JSONRanges*, Vector<JSONPData>* jsonpResults);
    ~JSONParseState();

    ParserMode mode() const { return sinkMode == JSONParseSinkMode::Strict ? StrictJSON : sinkMode == JSONParseSinkMode::Sloppy ? SloppyJSON : parserMode; }
    bool iterative() const { return sinkMode == JSONParseSinkMode::Any && isIterative; }
    JSONRanges* ranges() const { return sinkMode == JSONParseSinkMode::Any ? sourceRanges : nullptr; }

    ALWAYS_INLINE Structure* pendingPropertyStructure() const
    {
        return top.propertyStructureID ? top.propertyStructureID.decode() : nullptr;
    }

    ALWAYS_INLINE JSArray* createEmptyArray()
    {
        return createEmptyArraySlow();
    }

    ALWAYS_INLINE JSObject* createDefaultEmptyObject()
    {
        return JSFinalObject::createDefaultEmptyObject(globalObject);
    }

    // Saves only kind and elementStackBase when the parent is a non-iterative Array or None; for an Object, decodes
    // propertyStructure into a pointer slot on the stack so ConservativeRoots keeps the pending Structure alive.
    ALWAYS_INLINE void saveTopFrame(SavedFrame& saved, Structure* pendingStructure)
    {
        JSONParseFrameKind kind = top.kind;
        saved.kind = kind;
        if (!iterative() && (kind == JSONParseFrameKind::Array || kind == JSONParseFrameKind::None)) {
            saved.elementStackBase = top.elementStackBase;
            return;
        }
        saved.structureNameIndex = top.structureNameIndex;
        saved.elementStackBase = top.elementStackBase;
        saved.container = top.container;
        saved.propertyStructure = pendingStructure;
        saved.structureID = top.structureID;
        saved.propertyOffset = top.propertyOffset;
    }

    ALWAYS_INLINE bool beginContainer(Frame&& frame, Structure* pendingStructure, size_t start)
    {
        if (!ranges() && savedFrameCount < savedFrames.size()) [[likely]] {
            saveTopFrame(savedFrames[savedFrameCount++], pendingStructure);
            top.kind = frame.kind;
            top.structureNameIndex = frame.structureNameIndex;
            top.elementStackBase = frame.elementStackBase;
            top.container = frame.container;
            top.structureID = frame.structureID;
            top.propertyStructureID = frame.propertyStructureID;
            top.propertyOffset = frame.propertyOffset;
            return true;
        }
        return beginContainerSlow(WTF::move(frame), start);
    }

    ALWAYS_INLINE bool endContainer(JSValue value, size_t end)
    {
        if (frames.isEmpty()) [[likely]] {
            unsigned index = savedFrameCount - 1;
            RELEASE_ASSERT(index < savedFrames.size());
            savedFrameCount = index;
            const SavedFrame& saved = savedFrames[index];
            JSONParseFrameKind kind = saved.kind;
            top.kind = kind;
            if (!iterative()) {
                if (kind == JSONParseFrameKind::Array) {
                    top.elementStackBase = saved.elementStackBase;
                    top.propertyStructureID = { };
                    elementStack.append(value);
                    if (elementStack.hasOverflowed()) [[unlikely]]
                        return throwOutOfMemory();
                    return true;
                }
                if (kind == JSONParseFrameKind::None) {
                    top.propertyStructureID = { };
                    result = value;
                    return true;
                }
            }
            top.structureNameIndex = saved.structureNameIndex;
            top.elementStackBase = saved.elementStackBase;
            top.container = saved.container;
            top.structureID = saved.structureID;
            top.propertyStructureID = saved.propertyStructure ? StructureID::encode(saved.propertyStructure) : StructureID();
            top.propertyOffset = saved.propertyOffset;
            if (!iterative() && mode() == StrictJSON && kind == JSONParseFrameKind::Object && top.propertyStructureID) [[likely]]
                return storeTransition(top, value);
            return deliver(value);
        }
        return endContainerSlow(value, end);
    }

    NEVER_INLINE bool beginContainerSlow(Frame&&, size_t start);
    NEVER_INLINE bool endContainerSlow(JSValue, size_t end);
    NEVER_INLINE bool deliver(JSValue);
    NEVER_INLINE bool storeProperty(Frame&, JSValue);
    NEVER_INLINE COLD bool throwOutOfMemory();
    NEVER_INLINE JSArray* createEmptyArraySlow();
    NEVER_INLINE void recordValueRange(JSValue);
    NEVER_INLINE void growOutOfLineStorage(JSObject*, StructureID originalStructureID, StructureID newStructureID);
    template<typename KeyCharType> NEVER_INLINE void resolveKeySlow(std::span<const KeyCharType>, size_t charactersToEnd);
    NEVER_INLINE JSArray* materializeArray(unsigned stackBase);

    static ALWAYS_INLINE unsigned outOfLineCapacityOf(const Structure* structure)
    {
        static_assert(outOfLineGrowthFactor == 2);
        PropertyOffset maxOffset = structure->maxOffset();
        if (maxOffset < firstOutOfLineOffset) [[likely]]
            return 0;
        unsigned outOfLineSize = static_cast<unsigned>(maxOffset - firstOutOfLineOffset) + 1;
        if (outOfLineSize <= initialOutOfLineCapacity)
            return initialOutOfLineCapacity;
        return WTF::roundUpToPowerOfTwo(outOfLineSize);
    }

    ALWAYS_INLINE bool storeTransition(Frame& frame, JSValue value)
    {
        JSObject* object = frame.container;
        StructureID newStructureID = std::exchange(frame.propertyStructureID, StructureID());
        PropertyOffset offset = frame.propertyOffset;
        // Both capacities are zero while the properties still fit in inline storage, which
        // is the common case, and reading them means touching two Structures.
        if (offset >= firstOutOfLineOffset) [[unlikely]] {
            if (outOfLineCapacityOf(frame.structureID.decode()) != outOfLineCapacityOf(newStructureID.decode())) [[unlikely]]
                growOutOfLineStorage(object, frame.structureID, newStructureID);
        }

        validateOffset(offset);
        ASSERT(newStructureID.decode()->isValidOffset(offset));
        // A property addition transition keeps the cell's type, inline flags, and indexing type,
        // so only the StructureID changes, and one barrier covers both stores.
        ASSERT(newStructureID.decode()->typeInfo().type() == frame.structureID.decode()->typeInfo().type());
        ASSERT(newStructureID.decode()->indexingModeIncludingHistory() == frame.structureID.decode()->indexingModeIncludingHistory());
        object->putDirectWithoutBarrier(offset, value);
        object->setStructureIDDirectly(newStructureID);
        vm.writeBarrier(object);
        ASSERT(!newStructureID.decode()->mayBePrototype());
        frame.structureID = newStructureID;
        return true;
    }

    ALWAYS_INLINE bool storeObjectValue(JSValue value)
    {
        RELEASE_ASSERT(top.kind == JSONParseFrameKind::Object);
        if constexpr (sinkMode == JSONParseSinkMode::Any) {
            if (ranges()) [[unlikely]] {
                recordValueRange(value);
                return deliver(value);
            }
        }
        if (top.propertyStructureID) [[likely]]
            return storeTransition(top, value);
        return deliver(value);
    }

    // Same as deliver(), with the common cases of a parse without source ranges in line. A leaf value runs
    // no user code, so the object's structure is still the one its pending transition starts from, in any mode.
    template<bool isLeaf = false>
    ALWAYS_INLINE bool storeValue(JSValue value)
    {
        if (!iterative()) {
            if (top.kind == JSONParseFrameKind::Array) {
                elementStack.append(value);
                if (elementStack.hasOverflowed()) [[unlikely]]
                    return throwOutOfMemory();
                return true;
            }
            if (top.kind == JSONParseFrameKind::Object && (isLeaf || mode() == StrictJSON) && top.propertyStructureID)
                return storeTransition(top, value);
        } else if (isLeaf && top.kind == JSONParseFrameKind::Object && top.propertyStructureID)
            return storeTransition(top, value);
        return deliver(value);
    }

    ALWAYS_INLINE bool leafValue(JSValue value)
    {
        if constexpr (sinkMode == JSONParseSinkMode::Any) {
            if (ranges())
                recordValueRange(value);
        }
        return storeValue<true>(value);
    }

    JSGlobalObject* const globalObject;
    VM& vm;
    JSONCache& jsonCache;
    CodeBlock* const nullOrCodeBlock;
    static constexpr bool is8Bit = std::is_same_v<CharType, Latin1Character>;
    const ParserMode parserMode;
    const bool isIterative;
    const std::span<const CharType> input;
    JSONRanges* const sourceRanges;
    Vector<JSONPData>* const jsonpResults;
    Frame top { };
    std::array<SavedFrame, 32> savedFrames;
    unsigned savedFrameCount { 0 };
    Vector<Frame, sinkMode == JSONParseSinkMode::Any ? 16 : 0> frames;
    Vector<Identifier, sinkMode == JSONParseSinkMode::Strict ? 0 : 4> pendingPropertyNames;
    MarkedArgumentBuffer frameCells;
    MarkedArgumentBuffer elementStack;
    [[no_unique_address]] std::conditional_t<sinkMode != JSONParseSinkMode::Strict, HashSet<JSObject*>, EmptyField<0>> visitedUnderscoreProto;
    [[no_unique_address]] std::conditional_t<sinkMode == JSONParseSinkMode::Any, Vector<JSONRanges::Entry, 8>, EmptyField<1>> rangesStack;
    [[no_unique_address]] std::conditional_t<sinkMode == JSONParseSinkMode::Any, JSONRanges::Entry, EmptyField<2>> lastValueRange;
    [[no_unique_address]] std::conditional_t<sinkMode == JSONParseSinkMode::Any, WTF::Range<unsigned>, EmptyField<3>> valueRange;
    std::optional<JSONCache::ParsingScope> parsingScope;
    [[no_unique_address]] std::conditional_t<sinkMode == JSONParseSinkMode::Any, Vector<JSONPPathEntry>, EmptyField<4>> jsonpPath;
    [[no_unique_address]] std::conditional_t<sinkMode == JSONParseSinkMode::Any, JSONPPathEntry, EmptyField<5>> jsonpEntry;
    JSValue result;
    JSValue pendingObjectValue { };
    ASCIILiteral errorMessage { };
    JSONParseFailure failure { };
};

// The state whose sink takes SinkCharType.
template<typename SinkCharType, JSONParseSinkMode sinkMode> using JSONParseStateFor = JSONParseState<StateCharacter<SinkCharType>, sinkMode>;

template<typename CharType, JSONParseSinkMode sinkMode>
ALWAYS_INLINE JSONParseStateFor<CharType, sinkMode>& jsonParseState(JSONParseSink<CharType, sinkMode>& sink)
{
    SUPPRESS_MEMORY_UNSAFE_CAST return static_cast<JSONParseStateFor<CharType, sinkMode>&>(sink);
}

template<typename CharType, JSONParseSinkMode sinkMode>
ALWAYS_INLINE bool JSONParseSink<CharType, sinkMode>::beginArray(size_t start)
{
    auto& state = jsonParseState(*this);
    if (!state.iterative()) {
        unsigned stackBase = static_cast<unsigned>(state.elementStack.size());
        if (state.savedFrameCount < state.savedFrames.size()) [[likely]] {
            state.saveTopFrame(state.savedFrames[state.savedFrameCount++], state.pendingPropertyStructure());
            state.top.kind = JSONParseFrameKind::Array;
            state.top.elementStackBase = stackBase;
            state.top.propertyStructureID = { };
            return true;
        }
        return state.beginContainerSlow({ .elementStackBase = stackBase, .kind = JSONParseFrameKind::Array }, start);
    }
    Structure* pendingStructure = state.pendingPropertyStructure();
    JSArray* array = state.createEmptyArray();
    ensureStillAliveHere(pendingStructure);
    if (!array) [[unlikely]]
        return false;
    return state.beginContainer({ .container = array, .kind = JSONParseFrameKind::Array }, pendingStructure, start);
}

template<typename CharType, JSONParseSinkMode sinkMode>
ALWAYS_INLINE bool JSONParseSink<CharType, sinkMode>::endArray(size_t end)
{
    auto& state = jsonParseState(*this);
    RELEASE_ASSERT(state.top.kind == JSONParseFrameKind::Array);
    if (state.iterative())
        return state.endContainer(state.top.container, end);
    unsigned stackBase = state.top.elementStackBase;
    JSArray* array = state.elementStack.size() == stackBase ? state.createEmptyArray() : state.materializeArray(stackBase);
    state.elementStack.shrink(stackBase);
    if (!array) [[unlikely]]
        return false;
    return state.endContainer(array, end);
}

template<typename CharType, JSONParseSinkMode sinkMode>
ALWAYS_INLINE bool JSONParseSink<CharType, sinkMode>::emptyArray(size_t start, size_t end)
{
    auto& state = jsonParseState(*this);
    if (state.ranges()) [[unlikely]]
        return beginArray(start) && endArray(end);
    Structure* pendingStructure = state.pendingPropertyStructure();
    JSArray* array = state.createEmptyArray();
    ensureStillAliveHere(pendingStructure);
    if (!array) [[unlikely]]
        return false;
    return state.template storeValue<true>(array);
}

template<typename CharType, JSONParseSinkMode sinkMode>
ALWAYS_INLINE bool JSONParseSink<CharType, sinkMode>::beginObject(size_t start)
{
    auto& state = jsonParseState(*this);
    Structure* pendingStructure = state.pendingPropertyStructure();
    JSObject* object = state.createDefaultEmptyObject();
    ensureStillAliveHere(pendingStructure);
    StructureID structureID = object->structureID();
    uint8_t nameIndex = state.mode() == StrictJSON ? static_cast<uint8_t>(JSONCache::nameIndex(structureID)) : 0;
    if (!state.ranges() && state.savedFrameCount < state.savedFrames.size()) [[likely]] {
        state.saveTopFrame(state.savedFrames[state.savedFrameCount++], pendingStructure);
        state.top.kind = JSONParseFrameKind::Object;
        state.top.structureNameIndex = nameIndex;
        state.top.container = object;
        state.top.structureID = structureID;
        state.top.propertyStructureID = { };
        return true;
    }
    return state.beginContainerSlow({ .container = object, .structureID = structureID, .kind = JSONParseFrameKind::Object, .structureNameIndex = nameIndex }, start);
}

template<typename CharType, JSONParseSinkMode sinkMode>
ALWAYS_INLINE bool JSONParseSink<CharType, sinkMode>::endObject(size_t end)
{
    auto& state = jsonParseState(*this);
    RELEASE_ASSERT(state.top.kind == JSONParseFrameKind::Object);
    return state.endContainer(state.top.container, end);
}

template<typename CharType, JSONParseSinkMode sinkMode>
ALWAYS_INLINE bool JSONParseSink<CharType, sinkMode>::emptyObject(size_t start, size_t end)
{
    auto& state = jsonParseState(*this);
    if (state.ranges()) [[unlikely]]
        return beginObject(start) && endObject(end);
    Structure* pendingStructure = state.pendingPropertyStructure();
    JSObject* object = state.createDefaultEmptyObject();
    ensureStillAliveHere(pendingStructure);
    return state.template storeValue<true>(object);
}

template<typename CharType, JSONParseSinkMode sinkMode>
ALWAYS_INLINE void JSONParseSink<CharType, sinkMode>::beginCacheScope()
{
    auto& state = jsonParseState(*this);
    RELEASE_ASSERT(!state.parsingScope);
    state.parsingScope.emplace(state.jsonCache);
}

template<typename CharType, JSONParseSinkMode sinkMode>
ALWAYS_INLINE void JSONParseSink<CharType, sinkMode>::key(std::span<const CharType> characters NOESCAPE, size_t charactersToEnd)
{
    jsonParseState(*this).resolveKeySlow(stateCharacters(characters), charactersToEnd);
}

template<typename CharType, JSONParseSinkMode sinkMode>
ALWAYS_INLINE void JSONParseSink<CharType, sinkMode>::decodedKey(JSONParseInput8 characters8 NOESCAPE, JSONParseInput16 characters16 NOESCAPE)
{
    auto& state = jsonParseState(*this);
    characters16.empty() ? state.resolveKeySlow(stateCharacters(characters8), 0) : state.resolveKeySlow(characters16, 0);
}

// The key and the colon after it at remaining, when JSONCache predicts them for the innermost object's Structure,
// which then becomes the pending property: their length, or 0.
template<typename CharType, JSONParseSinkMode sinkMode>
ALWAYS_INLINE size_t JSONParseSink<CharType, sinkMode>::consumeCachedKey(std::span<const CharType> remaining NOESCAPE)
{
    auto& state = jsonParseState(*this);
    auto& frame = state.top;
    RELEASE_ASSERT(frame.kind == JSONParseFrameKind::Object && state.mode() == StrictJSON && !state.iterative());
    auto* entry = state.jsonCache.findName(frame.structureID, frame.structureNameIndex, stateCharacters(remaining));
    if (!entry)
        return 0;
    frame.structureNameIndex = static_cast<uint8_t>(entry->toNameIndex);
    frame.propertyStructureID = entry->to.value();
    frame.propertyOffset = entry->offset;
    return entry->textLength;
}

template<typename CharType, JSONParseSinkMode sinkMode>
ALWAYS_INLINE bool JSONParseSink<CharType, sinkMode>::stringValue(size_t start, size_t length, bool cache)
{
    auto& state = jsonParseState(*this);
    RELEASE_ASSERT(start <= state.input.size() && length <= state.input.size() - start);
    Structure* pendingStructure = state.pendingPropertyStructure();
    // These characters are the source text between the quotes, which is how LiteralParser's
    // currentStringIsSourceText() reads a string without escapes in strict JSON.
    JSString* string = state.jsonCache.makeJSString(state.vm, state.input.subspan(start, length), state.mode() == StrictJSON);
    ensureStillAliveHere(pendingStructure);
    if (cache) {
        // The source text from the opening quote to the closing one is exactly what a later match compares against.
        RELEASE_ASSERT(state.is8Bit && state.mode() == StrictJSON && start && length < state.input.size() - start);
        if constexpr (std::is_same_v<CharType, uint8_t>)
            state.jsonCache.addString(state.input.subspan(start - 1), length + 2, string);
    }
    return state.leafValue(string);
}

template<typename CharType, JSONParseSinkMode sinkMode>
ALWAYS_INLINE bool JSONParseSink<CharType, sinkMode>::decodedStringValue(JSONParseInput8 characters8 NOESCAPE, JSONParseInput16 characters16 NOESCAPE)
{
    auto& state = jsonParseState(*this);
    Structure* pendingStructure = state.pendingPropertyStructure();
    JSString* string = characters16.empty() ? state.jsonCache.makeJSString(state.vm, stateCharacters(characters8), false) : state.jsonCache.makeJSString(state.vm, characters16, false);
    ensureStillAliveHere(pendingStructure);
    return state.leafValue(string);
}

template<typename CharType, JSONParseSinkMode sinkMode>
ALWAYS_INLINE bool JSONParseSink<CharType, sinkMode>::cachedStringValue(std::span<const CharType> remaining NOESCAPE, size_t& length)
{
    auto& state = jsonParseState(*this);
    // JSONCache reads remaining as a string token from its opening quote.
    RELEASE_ASSERT(state.is8Bit && state.mode() == StrictJSON && !remaining.empty());
    if constexpr (std::is_same_v<CharType, uint8_t>) {
        if (auto* entry = state.jsonCache.findOrCreateString(state.vm, stateCharacters(remaining), state.top.propertyStructureID)) {
            length = entry->textLength();
            return state.leafValue(entry->string());
        }
    }
    return true;
}

template<typename CharType, JSONParseSinkMode sinkMode>
ALWAYS_INLINE bool JSONParseSink<CharType, sinkMode>::int32Value(int32_t value)
{
    return jsonParseState(*this).leafValue(jsNumber(value));
}

template<typename CharType, JSONParseSinkMode sinkMode>
ALWAYS_INLINE bool JSONParseSink<CharType, sinkMode>::numberValue(double value)
{
    return jsonParseState(*this).leafValue(jsNumber(purifyNaN(value)));
}

template<typename CharType, JSONParseSinkMode sinkMode>
ALWAYS_INLINE bool JSONParseSink<CharType, sinkMode>::literalValue(JSONParseLiteral literal)
{
    return jsonParseState(*this).leafValue(literal == JSONParseLiteral::Null ? jsNull() : jsBoolean(literal == JSONParseLiteral::True));
}

template<typename CharType, JSONParseSinkMode sinkMode>
ALWAYS_INLINE bool JSONParseSink<CharType, sinkMode>::stageCachedString(std::span<const CharType> remaining[[clang::noescape]], size_t& length)
{
    auto& state = jsonParseState(*this);
    RELEASE_ASSERT(state.top.kind == JSONParseFrameKind::Object && state.is8Bit && state.mode() == StrictJSON && !remaining.empty());
    if constexpr (std::is_same_v<CharType, uint8_t>) {
        if (auto* entry = state.jsonCache.findOrCreateString(state.vm, stateCharacters(remaining), state.top.propertyStructureID)) {
            length = entry->textLength();
            state.pendingObjectValue = entry->string();
            return true;
        }
    }
    return false;
}

template<typename CharType, JSONParseSinkMode sinkMode>
ALWAYS_INLINE void JSONParseSink<CharType, sinkMode>::stageObjectString(size_t start, size_t length, bool cache)
{
    auto& state = jsonParseState(*this);
    RELEASE_ASSERT(state.top.kind == JSONParseFrameKind::Object && start <= state.input.size() && length <= state.input.size() - start);
    Structure* pendingStructure = state.pendingPropertyStructure();
    JSString* string = state.jsonCache.makeJSString(state.vm, state.input.subspan(start, length), state.mode() == StrictJSON);
    ensureStillAliveHere(pendingStructure);
    if (cache) {
        RELEASE_ASSERT(state.is8Bit && state.mode() == StrictJSON && start && length < state.input.size() - start);
        if constexpr (std::is_same_v<CharType, uint8_t>)
            state.jsonCache.addString(state.input.subspan(start - 1), length + 2, string);
    }
    state.pendingObjectValue = string;
}

template<typename CharType, JSONParseSinkMode sinkMode>
ALWAYS_INLINE void JSONParseSink<CharType, sinkMode>::stageInt32(int32_t value)
{
    jsonParseState(*this).pendingObjectValue = jsNumber(value);
}

template<typename CharType, JSONParseSinkMode sinkMode>
ALWAYS_INLINE void JSONParseSink<CharType, sinkMode>::stageNumber(double value)
{
    jsonParseState(*this).pendingObjectValue = jsNumber(purifyNaN(value));
}

template<typename CharType, JSONParseSinkMode sinkMode>
ALWAYS_INLINE bool JSONParseSink<CharType, sinkMode>::commitObjectValue()
{
    auto& state = jsonParseState(*this);
    JSValue value = std::exchange(state.pendingObjectValue, JSValue());
    RELEASE_ASSERT(value);
    return state.storeObjectValue(value);
}

template<typename CharType, JSONParseSinkMode sinkMode>
ALWAYS_INLINE double JSONParseSink<CharType, sinkMode>::parseNumber(std::span<const CharType> remaining NOESCAPE, size_t& length)
{
    auto result = WTF::parseJSONDouble(stateCharacters(remaining), length);
    if (!result)
        length = 0;
    return result.value_or(0);
}

template<typename CharType, JSONParseSinkMode sinkMode>
ALWAYS_INLINE double JSONParseSink<CharType, sinkMode>::parseDoubleFromDecimalDigitsSlow(uint64_t mantissa, int64_t exponent)
{
    return WTF::parseDoubleFromDecimalDigitsSlow(mantissa, exponent);
}

} // namespace JSC
