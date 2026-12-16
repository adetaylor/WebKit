/*
 * Copyright (C) 2023 Igalia S.L. All rights reserved.
 * Copyright (C) 2025 Apple Inc. All rights reserved.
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
#include "WasmConstExprGenerator.h"

#if ENABLE(WEBASSEMBLY)

#include "JSCJSValueInlines.h"
#include "JSWebAssemblyArray.h"
#include "JSWebAssemblyInstance.h"
#include "JSWebAssemblyStruct.h"
#include "WasmModuleInformation.h"
#include "WasmOperationsInlines.h"
#include "WasmTypeDefinition.h"
#include <wtf/Assertions.h>
#include <wtf/ForbidHeapAllocation.h>
#include <wtf/text/MakeString.h>

namespace JSC { namespace Wasm {

class ConstExprInterpreter {
    WTF_FORBID_HEAP_ALLOCATION;
public:
    using UnexpectedResult = std::unexpected<String>;

    ConstExprInterpreter(size_t offsetInSource, const ModuleInformation& info, JSWebAssemblyInstance* instance)
        : m_offsetInSource(offsetInSource)
        , m_info(info)
        , m_instance(instance)
    {
    }

    std::expected<uint64_t, String> run(std::span<const uint8_t> bytes, uint32_t maxStackHeight)
    {
        Vector<ConstExprValue, 16> stack(ReserveCapacityTag { }, maxStackHeight);
        auto push = [&](ConstExprValue value) ALWAYS_INLINE_LAMBDA {
            stack.append(value);
        };
        auto pop = [&] ALWAYS_INLINE_LAMBDA {
            ASSERT(!stack.isEmpty());
            return stack.takeLast();
        };
        // Immediates are decoded without the length and overflow checks WTF::LEBDecoder makes,
        // because validation already accepted them. Most are a single byte.
        size_t offset = 0;
        auto varUInt32 = [&] ALWAYS_INLINE_LAMBDA -> uint32_t {
            uint8_t byte = bytes[offset++];
            if (!(byte & 0x80)) [[likely]]
                return byte;
            uint32_t value = byte & 0x7f;
            unsigned shift = 7;
            do {
                byte = bytes[offset++];
                value |= static_cast<uint32_t>(byte & 0x7f) << shift;
                shift += 7;
            } while (byte & 0x80);
            return value;
        };
        auto varInt64 = [&] ALWAYS_INLINE_LAMBDA -> int64_t {
            uint8_t byte = bytes[offset++];
            if (!(byte & 0x80)) [[likely]]
                return static_cast<int8_t>(byte << 1) >> 1;
            int64_t value = byte & 0x7f;
            unsigned shift = 7;
            do {
                byte = bytes[offset++];
                value |= static_cast<int64_t>(byte & 0x7f) << shift;
                shift += 7;
            } while (byte & 0x80);
            if (shift < 64 && (byte & 0x40))
                value |= -(static_cast<int64_t>(1) << shift);
            return value;
        };
        auto varInt32 = [&] ALWAYS_INLINE_LAMBDA {
            return static_cast<int32_t>(varInt64());
        };
        auto uint32 = [&] ALWAYS_INLINE_LAMBDA {
            uint32_t value;
            memcpySpan(asMutableByteSpan(value), bytes.subspan(offset, sizeof(value)));
            offset += sizeof(value);
            return value;
        };
        auto uint64 = [&] ALWAYS_INLINE_LAMBDA {
            uint64_t value;
            memcpySpan(asMutableByteSpan(value), bytes.subspan(offset, sizeof(value)));
            offset += sizeof(value);
            return value;
        };

        for (;;) {
            ASSERT(offset < bytes.size());
            OpType op = static_cast<OpType>(bytes[offset++]);
            ConstExprValue result;

            switch (op) {
            case I32Const:
                push(ConstExprValue(static_cast<uint64_t>(varInt32())));
                continue;
            case I64Const:
                push(ConstExprValue(static_cast<uint64_t>(varInt64())));
                continue;
            case F32Const:
                push(ConstExprValue(static_cast<uint64_t>(uint32())));
                continue;
            case F64Const:
                push(ConstExprValue(uint64()));
                continue;
            case RefNull:
                varInt32(); // Heap type, which only affects the static type of the null.
                push(ConstExprValue(static_cast<uint64_t>(JSValue::encode(jsNull()))));
                continue;
            case RefFunc:
                result = refFunc(FunctionSpaceIndex(varUInt32()));
                break;
            case GetGlobal:
                result = loadGlobal(varUInt32());
                break;
            case I32Add:
            case I64Add: {
                ConstExprValue rhs = pop();
                result = pop() + rhs;
                break;
            }
            case I32Sub:
            case I64Sub: {
                ConstExprValue rhs = pop();
                result = pop() - rhs;
                break;
            }
            case I32Mul:
            case I64Mul: {
                ConstExprValue rhs = pop();
                result = pop() * rhs;
                break;
            }
            case ExtSIMD: {
                uint32_t extOp = varUInt32();
                ASSERT_UNUSED(extOp, static_cast<ExtSIMDOpType>(extOp) == ExtSIMDOpType::V128Const);
                v128_t vector;
                memcpySpan(asMutableByteSpan(vector), bytes.subspan(offset, sizeof(vector)));
                offset += sizeof(vector);
                push(ConstExprValue(vector));
                continue;
            }
            case ExtGC: {
                switch (static_cast<ExtGCOpType>(varUInt32())) {
                case ExtGCOpType::RefI31:
                    result = refI31(pop());
                    break;
                case ExtGCOpType::AnyConvertExtern:
                    result = anyConvertExtern(pop());
                    break;
                case ExtGCOpType::ExternConvertAny:
                    // extern.convert_any leaves the operand exactly as it is.
                    continue;
                case ExtGCOpType::StructNewDefault:
                    result = createNewStruct(TypeSignatureIndex(varUInt32()));
                    if (result.isInvalid()) [[unlikely]]
                        return failedToAllocate("struct"_s, offset);
                    break;
                case ExtGCOpType::StructNew: {
                    TypeSignatureIndex typeIndex(varUInt32());
                    size_t fieldCount = m_info.rtt(typeIndex).fieldCount();
                    ASSERT(stack.size() >= fieldCount);
                    result = createNewStruct(typeIndex, stack.subspan(stack.size() - fieldCount));
                    stack.shrink(stack.size() - fieldCount);
                    if (result.isInvalid()) [[unlikely]]
                        return failedToAllocate("struct"_s, offset);
                    break;
                }
                case ExtGCOpType::ArrayNew: {
                    TypeSignatureIndex typeIndex(varUInt32());
                    // array.new pushes the element value before the size.
                    ConstExprValue size = pop();
                    ConstExprValue value = pop();
                    result = createNewArray(typeIndex, static_cast<uint32_t>(size.getValue()), value);
                    if (result.isInvalid()) [[unlikely]]
                        return failedToAllocate("array"_s, offset);
                    break;
                }
                case ExtGCOpType::ArrayNewDefault: {
                    TypeSignatureIndex typeIndex(varUInt32());
                    result = createNewDefaultArray(typeIndex, static_cast<uint32_t>(pop().getValue()));
                    if (result.isInvalid()) [[unlikely]]
                        return failedToAllocate("array"_s, offset);
                    break;
                }
                case ExtGCOpType::ArrayNewFixed: {
                    TypeSignatureIndex typeIndex(varUInt32());
                    size_t elementCount = varUInt32();
                    ASSERT(stack.size() >= elementCount);
                    result = createNewArray(typeIndex, stack.subspan(stack.size() - elementCount));
                    stack.shrink(stack.size() - elementCount);
                    if (result.isInvalid()) [[unlikely]]
                        return failedToAllocate("array"_s, offset);
                    break;
                }
                default:
                    RELEASE_ASSERT_NOT_REACHED();
                }
                break;
            }
            case End:
                ASSERT(stack.size() == 1);
                ASSERT(stack.last().type() != ConstExprValue::Vector);
                return stack.last().getValue();
            default:
                RELEASE_ASSERT_NOT_REACHED();
            }

            push(result);
        }
    }

private:
    enum InvalidTag { InvalidConstExpr };

    // Represents values that a constant expression may evaluate to.
    // If a constant expression allocates an object, it should be put in a Strong handle.
    struct ConstExprValue {
        enum ConstExprValueType : uint8_t {
            Invalid,
            Numeric,
            Vector,
            Ref,
        };

        ConstExprValue(InvalidTag)
            : m_type(ConstExprValueType::Invalid)
            , m_bits(0)
        { }

        ConstExprValue()
            : m_type(ConstExprValueType::Numeric)
            , m_bits(0)
        { }

        ConstExprValue(uint64_t value)
            : m_type(ConstExprValueType::Numeric)
            , m_bits(value)
        { }

        ConstExprValue(v128_t value)
            : m_type(ConstExprValueType::Vector)
            , m_vector(value)
        { }

        ConstExprValue(JSValue value)
            : m_type(ConstExprValueType::Ref)
            , m_bits(JSValue::encode(value))
        { }

        NODELETE bool isInvalid() const
        {
            return m_type == ConstExprValueType::Invalid;
        }

        NODELETE uint64_t getValue() const
        {
            ASSERT(m_type == ConstExprValueType::Numeric || m_type == ConstExprValueType::Ref);
            return m_bits;
        }

        NODELETE v128_t getVector() const
        {
            ASSERT(m_type == ConstExprValueType::Vector);
            return m_vector;
        }

        NODELETE ConstExprValueType type() const
        {
            return m_type;
        }

        NODELETE ConstExprValue operator+(ConstExprValue value) const
        {
            ASSERT(m_type == ConstExprValueType::Numeric);
            return ConstExprValue(m_bits + value.getValue());
        }

        NODELETE ConstExprValue operator-(ConstExprValue value) const
        {
            ASSERT(m_type == ConstExprValueType::Numeric);
            return ConstExprValue(m_bits - value.getValue());
        }

        NODELETE ConstExprValue operator*(ConstExprValue value) const
        {
            ASSERT(m_type == ConstExprValueType::Numeric);
            return ConstExprValue(m_bits * value.getValue());
        }

    private:
        ConstExprValueType m_type;
        union {
            uint64_t m_bits;
            v128_t m_vector;
        };
    };

    // Allocation is the only way evaluation can fail. The offset is passed in so that the message
    // names the same byte position the module parser would have reported.
    [[nodiscard]] NEVER_INLINE UnexpectedResult failedToAllocate(ASCIILiteral kind, size_t offset) const
    {
        return UnexpectedResult(makeString("WebAssembly.Module doesn't parse at byte "_s, String::number(m_offsetInSource + offset), ": Failed to allocate new "_s, kind));
    }

    ConstExprValue loadGlobal(uint32_t index)
    {
        if (m_info.globals[index].type.kind() == TypeKind::V128)
            return ConstExprValue(m_instance->loadV128Global(index));
        return ConstExprValue(m_instance->loadI64Global(index));
    }

    ConstExprValue refFunc(FunctionSpaceIndex index)
    {
        JSValue wrapper = m_instance->ensureFunctionWrapper(index);
        ASSERT(!wrapper.isNull());
        ASSERT(wrapper.isObject());
        m_keepAlive.appendWithCrashOnOverflow(asObject(wrapper));
        return ConstExprValue(wrapper);
    }

    ConstExprValue refI31(ConstExprValue value)
    {
        JSValue i31 = JSValue((((static_cast<int32_t>(value.getValue()) & 0x7fffffff) << 1) >> 1));
        ASSERT(i31.isInt32());
        return ConstExprValue(i31);
    }

    ConstExprValue anyConvertExtern(ConstExprValue reference)
    {
        // extern.internalize only rewrites doubles that fit an i31, so anything already known to be
        // an object reference passes through unchanged, and reusing it avoids a second keep-alive
        // entry for the same object.
        if (reference.type() == ConstExprValue::Numeric)
            return ConstExprValue(externInternalize(reference.getValue()));
        return reference;
    }

    // The allocating operations return an invalid value rather than an error, so that run() reports
    // the failure at the byte offset of the operation it is currently evaluating.
    ConstExprValue trackAllocation(JSValue result)
    {
        if (result.isNull()) [[unlikely]]
            return ConstExprValue(InvalidConstExpr);
        m_keepAlive.appendWithCrashOnOverflow(asObject(result));
        return ConstExprValue(result);
    }

    ConstExprValue createNewArray(WebAssemblyGCStructure* structure, uint32_t size, ConstExprValue value)
    {
        if (value.type() == ConstExprValue::Vector)
            return trackAllocation(arrayNew(m_instance, structure, size, value.getVector()));
        return trackAllocation(arrayNew(m_instance, structure, size, value.getValue()));
    }

    ConstExprValue createNewArray(TypeSignatureIndex typeIndex, uint32_t size, ConstExprValue value)
    {
        return createNewArray(m_instance->gcObjectStructure(typeIndex.rawIndex()), size, value);
    }

    ConstExprValue createNewDefaultArray(TypeSignatureIndex typeIndex, uint32_t size)
    {
        auto* structure = m_instance->gcObjectStructure(typeIndex.rawIndex());
        auto elementType = structure->rtt().elementType().type.unpacked();
        ConstExprValue initValue { };
        if (isRefType(elementType))
            initValue = { static_cast<uint64_t>(JSValue::encode(jsNull())) };
        if (elementType == Wasm::Types::V128)
            initValue = { vectorAllZeros() };
        return createNewArray(structure, size, initValue);
    }

    ConstExprValue createNewArray(TypeSignatureIndex typeIndex, std::span<const ConstExprValue> elements)
    {
        auto* structure = m_instance->gcObjectStructure(typeIndex.rawIndex());
        VM& vm = m_instance->vm();
        JSWebAssemblyArray* array = JSWebAssemblyArray::tryCreate(vm, structure, elements.size());
        if (!array) [[unlikely]]
            return ConstExprValue(InvalidConstExpr);
        m_keepAlive.appendWithCrashOnOverflow(array);

        if (structure->rtt().elementType().type.unpacked().isV128()) {
            auto span = array->span<v128_t>();
            for (size_t i = 0; i < elements.size(); ++i)
                span[i] = elements[i].getVector();
        } else {
            array->visitSpanNonVector([&]<typename T>(std::span<T> span) ALWAYS_INLINE_LAMBDA {
                for (size_t i = 0; i < elements.size(); ++i)
                    span[i] = static_cast<T>(elements[i].getValue());
            });
            if (array->elementsAreRefTypes())
                vm.writeBarrier(array);
        }
        return ConstExprValue(JSValue(array));
    }

    ConstExprValue createNewStruct(TypeSignatureIndex typeIndex)
    {
        auto* structure = m_instance->gcObjectStructure(typeIndex.rawIndex());
        return trackAllocation(structNew(m_instance, structure, static_cast<bool>(UseDefaultValue::Yes), nullptr));
    }

    ConstExprValue createNewStruct(TypeSignatureIndex typeIndex, std::span<const ConstExprValue> fields)
    {
        auto* structure = m_instance->gcObjectStructure(typeIndex.rawIndex());
        JSWebAssemblyStruct* structObject = JSWebAssemblyStruct::tryCreate(m_instance->vm(), structure);
        if (!structObject) [[unlikely]]
            return ConstExprValue(InvalidConstExpr);
        m_keepAlive.appendWithCrashOnOverflow(structObject);

        ASSERT(fields.size() == structure->rtt().fieldCount());
        for (size_t i = 0; i < fields.size(); ++i) {
            if (fields[i].type() == ConstExprValue::Vector)
                structObject->set(i, fields[i].getVector());
            else
                structObject->set(i, fields[i].getValue());
        }
        return ConstExprValue(JSValue(structObject));
    }

    const size_t m_offsetInSource;
    SUPPRESS_UNCOUNTED_MEMBER const ModuleInformation& m_info;
    JSWebAssemblyInstance* const m_instance;
    MarkedArgumentBufferWithSize<16> m_keepAlive;
};

std::expected<uint64_t, String> evaluateExtendedConstExpr(const ModuleInformation::ConstantExpression& constantExpression, JSWebAssemblyInstance* instance, const ModuleInformation& info)
{
    ConstExprInterpreter interpreter(constantExpression.sourceOffset, info, instance);
    return interpreter.run(constantExpression.bytes.span(), constantExpression.maxStackHeight);
}

} } // namespace JSC::Wasm

#endif // ENABLE(WEBASSEMBLY)
