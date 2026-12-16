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

#include "config.h"

#include "Helpers/Test.h"
#include <JavaScriptCore/APICast.h>
#include <JavaScriptCore/InitializeThreading.h>
#include <JavaScriptCore/JSCConfig.h>
#include <JavaScriptCore/JSContextRef.h>
#include <JavaScriptCore/JSGlobalObject.h>
#include <JavaScriptCore/JSLock.h>
#include <JavaScriptCore/JSObjectRef.h>
#include <JavaScriptCore/JSRetainPtr.h>
#include <JavaScriptCore/JSStringRef.h>
#include <JavaScriptCore/JSTypedArray.h>
#include <JavaScriptCore/JSValueRef.h>
#include <JavaScriptCore/Options.h>
#include <bit>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <iomanip>
#include <span>
#include <string>
#include <vector>
#include <wtf/MonotonicTime.h>
#include <wtf/text/ASCIILiteral.h>
#include <wtf/text/StringView.h>

// Throughput of JavaScriptCore's WebAssembly binary parser, section decoder, type canonicalizer, streaming parser,
// and function-body validator, one TEST per input shape. Each test calls production WebAssembly entry points
// (WebAssembly.validate, new WebAssembly.Module, and the streaming parser). By default each TEST makes one pass over
// its deterministic input and checks a checksum of the verdicts, module metadata, and error messages. With
// WEBKIT_RUN_BENCHMARKS=1 in the environment it then repeats the pass a fixed number of times and prints
// "<Name>: <ms> ms <MB/s> MB/s checksum=<hex>". Nothing asserts on time.
//
// The generators between BEGIN GENERATORS and END GENERATORS use only the C++ standard library.

namespace TestWebKitAPI {

namespace {

// BEGIN GENERATORS
class PRNG {
public:
    explicit PRNG(uint32_t seed)
        : m_state(seed)
    {
    }

    uint32_t next()
    {
        m_state = m_state * 1664525u + 1013904223u;
        return m_state;
    }

    uint32_t below(uint32_t n)
    {
        return (next() >> 8) % n;
    }

private:
    uint32_t m_state;
};

using Bytes = std::vector<uint8_t>;

namespace WasmEnc {

// Section IDs (in binary ordering: Type=1, Import=2, Function=3, Table=4, Memory=5,
// Exception=13, Global=6, Export=7, Start=8, Element=9, DataCount=12, Code=10, Data=11).
static constexpr uint8_t sectionCustom = 0;
static constexpr uint8_t sectionType = 1;
static constexpr uint8_t sectionImport = 2;
static constexpr uint8_t sectionFunction = 3;
static constexpr uint8_t sectionTable = 4;
static constexpr uint8_t sectionMemory = 5;
static constexpr uint8_t sectionGlobal = 6;
static constexpr uint8_t sectionExport = 7;
static constexpr uint8_t sectionStart = 8;
static constexpr uint8_t sectionElement = 9;
static constexpr uint8_t sectionCode = 10;
static constexpr uint8_t sectionData = 11;
static constexpr uint8_t sectionDataCount = 12;
static constexpr uint8_t sectionException = 13;

// Value & storage types.
static constexpr uint8_t typeI32 = 0x7f;
static constexpr uint8_t typeI64 = 0x7e;
static constexpr uint8_t typeF32 = 0x7d;
static constexpr uint8_t typeF64 = 0x7c;
static constexpr uint8_t typeV128 = 0x7b;
static constexpr uint8_t typeI8 = 0x78;
static constexpr uint8_t typeI16 = 0x77;
static constexpr uint8_t typeFuncRef = 0x70;
static constexpr uint8_t typeExternRef = 0x6f;
static constexpr uint8_t typeAnyRef = 0x6e;
static constexpr uint8_t typeI31Ref = 0x6c;
static constexpr uint8_t typeStructRef = 0x6b;
static constexpr uint8_t typeExnRef = 0x69;
static constexpr uint8_t typeRefNull = 0x63;
static constexpr uint8_t typeRef = 0x64;
static constexpr uint8_t typeVoid = 0x40;

// Type constructors.
static constexpr uint8_t typeFunc = 0x60;
static constexpr uint8_t typeStruct = 0x5f;
static constexpr uint8_t typeArray = 0x5e;
static constexpr uint8_t typeSub = 0x50;
static constexpr uint8_t typeSubFinal = 0x4f;
static constexpr uint8_t typeRec = 0x4e;

// External kinds.
static constexpr uint8_t extFunc = 0x00;
static constexpr uint8_t extTable = 0x01;
static constexpr uint8_t extMemory = 0x02;
static constexpr uint8_t extGlobal = 0x03;

// Core opcodes.
static constexpr uint8_t opUnreachable = 0x00;
static constexpr uint8_t opNop = 0x01;
static constexpr uint8_t opBlock = 0x02;
static constexpr uint8_t opLoop = 0x03;
static constexpr uint8_t opIf = 0x04;
static constexpr uint8_t opElse = 0x05;
static constexpr uint8_t opTry = 0x06;
static constexpr uint8_t opCatch = 0x07;
static constexpr uint8_t opThrow = 0x08;
static constexpr uint8_t opRethrow = 0x09;
static constexpr uint8_t opThrowRef = 0x0a;
static constexpr uint8_t opEnd = 0x0b;
static constexpr uint8_t opBr = 0x0c;
static constexpr uint8_t opBrIf = 0x0d;
static constexpr uint8_t opBrTable = 0x0e;
static constexpr uint8_t opCall = 0x10;
static constexpr uint8_t opCallIndirect = 0x11;
static constexpr uint8_t opCatchAll = 0x19;
static constexpr uint8_t opDrop = 0x1a;
static constexpr uint8_t opTryTable = 0x1f;

static constexpr uint8_t opLocalGet = 0x20;
static constexpr uint8_t opLocalSet = 0x21;
static constexpr uint8_t opLocalTee = 0x22;
static constexpr uint8_t opGlobalGet = 0x23;
static constexpr uint8_t opGlobalSet = 0x24;

static constexpr uint8_t opI32Load = 0x28;
static constexpr uint8_t opI32Store = 0x36;

static constexpr uint8_t opI32Const = 0x41;
static constexpr uint8_t opI64Const = 0x42;
static constexpr uint8_t opF64Const = 0x44;

static constexpr uint8_t opI32Eqz = 0x45;
static constexpr uint8_t opI32LtS = 0x48;

static constexpr uint8_t opI32Add = 0x6a;
static constexpr uint8_t opI32Sub = 0x6b;
static constexpr uint8_t opI32Mul = 0x6c;
static constexpr uint8_t opI32And = 0x71;
static constexpr uint8_t opI32Or = 0x72;
static constexpr uint8_t opI32Xor = 0x73;
static constexpr uint8_t opI32Shl = 0x74;
static constexpr uint8_t opI32Rotl = 0x77;

static constexpr uint8_t opI64Add = 0x7c;
static constexpr uint8_t opI64Xor = 0x85;

static constexpr uint8_t opF64Add = 0xa0;
static constexpr uint8_t opF64Mul = 0xa2;

static constexpr uint8_t opI32WrapI64 = 0xa7;
static constexpr uint8_t opI64ExtendI32S = 0xac;
static constexpr uint8_t opF64ConvertI32S = 0xb7;

// Prefix opcodes.
static constexpr uint8_t opPrefixGC = 0xfb;
static constexpr uint8_t opPrefixSIMD = 0xfd;
static constexpr uint8_t opPrefixAtomic = 0xfe;

} // namespace WasmEnc

class Builder {
public:
    void u8(uint8_t value)
    {
        m_bytes.push_back(value);
    }

    void bytes(std::span<const uint8_t> data)
    {
        m_bytes.insert(m_bytes.end(), data.begin(), data.end());
    }

    void bytes(const Bytes& other)
    {
        m_bytes.insert(m_bytes.end(), other.begin(), other.end());
    }

    void u32(uint32_t value)
    {
        do {
            uint8_t byte = static_cast<uint8_t>(value & 0x7fu);
            value >>= 7;
            if (value)
                byte |= 0x80u;
            m_bytes.push_back(byte);
        } while (value);
    }

    void s32(int32_t value)
    {
        bool more = true;
        while (more) {
            uint8_t byte = static_cast<uint8_t>(value & 0x7f);
            value >>= 7;
            if ((!value && !(byte & 0x40)) || (value == -1 && (byte & 0x40)))
                more = false;
            else
                byte |= 0x80u;
            m_bytes.push_back(byte);
        }
    }

    void s64(int64_t value)
    {
        bool more = true;
        while (more) {
            uint8_t byte = static_cast<uint8_t>(value & 0x7f);
            value >>= 7;
            if ((!value && !(byte & 0x40)) || (value == -1 && (byte & 0x40)))
                more = false;
            else
                byte |= 0x80u;
            m_bytes.push_back(byte);
        }
    }

    void f64(double value)
    {
        uint64_t bits = std::bit_cast<uint64_t>(value);
        for (unsigned shift = 0; shift < 64; shift += 8)
            m_bytes.push_back(static_cast<uint8_t>((bits >> shift) & 0xffu));
    }

    void str(const std::string& text)
    {
        u32(static_cast<uint32_t>(text.size()));
        for (char c : text)
            m_bytes.push_back(static_cast<uint8_t>(c));
    }

    void header()
    {
        static constexpr uint8_t wasmHeader[8] = { 0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00 };
        bytes(std::span<const uint8_t>(wasmHeader));
    }

    void section(uint8_t id, const Bytes& payload)
    {
        u8(id);
        u32(static_cast<uint32_t>(payload.size()));
        bytes(payload);
    }

    void customSection(const std::string& name, const Bytes& payload)
    {
        Builder content;
        content.str(name);
        content.bytes(payload);
        section(WasmEnc::sectionCustom, content.take());
    }

    void funcType(const std::vector<uint8_t>& params, const std::vector<uint8_t>& results)
    {
        u8(WasmEnc::typeFunc);
        u32(static_cast<uint32_t>(params.size()));
        bytes(params);
        u32(static_cast<uint32_t>(results.size()));
        bytes(results);
    }

    void funcBody(const std::vector<std::pair<uint32_t, uint8_t>>& locals, const Bytes& code)
    {
        Builder body;
        body.u32(static_cast<uint32_t>(locals.size()));
        for (const auto& entry : locals) {
            body.u32(entry.first);
            body.u8(entry.second);
        }
        body.bytes(code);
        body.u8(WasmEnc::opEnd);
        Bytes encoded = body.take();
        u32(static_cast<uint32_t>(encoded.size()));
        bytes(encoded);
    }

    void simdOp(uint32_t extOp)
    {
        u8(WasmEnc::opPrefixSIMD);
        u32(extOp);
    }

    void gcOp(uint32_t extOp)
    {
        u8(WasmEnc::opPrefixGC);
        u32(extOp);
    }

    void atomicOp(uint32_t extOp)
    {
        u8(WasmEnc::opPrefixAtomic);
        u32(extOp);
    }

    size_t size() const { return m_bytes.size(); }
    const Bytes& data() const { return m_bytes; }

    Bytes take()
    {
        Bytes out;
        out.swap(m_bytes);
        return out;
    }

private:
    Bytes m_bytes;
};

// 1. LEB128Heavy: ~512 KB module dense with 1-5 byte u32/s32 and 1-10 byte s64 LEB128 immediates.
static std::vector<Bytes> generateLEB128Heavy()
{
    PRNG rng(101);
    Builder mod;
    mod.header();

    Builder types;
    types.u32(1);
    types.funcType({ WasmEnc::typeI32, WasmEnc::typeI64 }, { WasmEnc::typeI64 });
    mod.section(WasmEnc::sectionType, types.take());

    static constexpr uint32_t funcCount = 8;
    Builder funcs;
    funcs.u32(funcCount);
    for (uint32_t i = 0; i < funcCount; ++i)
        funcs.u32(0);
    mod.section(WasmEnc::sectionFunction, funcs.take());

    Builder mems;
    mems.u32(1);
    mems.u8(0x00);
    mems.u32(4);
    mod.section(WasmEnc::sectionMemory, mems.take());

    Builder exps;
    exps.u32(1);
    exps.str("run");
    exps.u8(WasmEnc::extFunc);
    exps.u32(0);
    mod.section(WasmEnc::sectionExport, exps.take());

    Builder code;
    code.u32(funcCount);
    for (uint32_t f = 0; f < funcCount; ++f) {
        Builder body;
        // 200 i32 locals (indices 2..201) and 200 i64 locals (indices 202..401) exercise 1- and 2-byte varuint32.
        static constexpr size_t targetFuncBytes = 64 * 1024;
        while (body.size() < targetFuncBytes) {
            // Varied 1..5-byte signed 32-bit immediates.
            int32_t i32Choices[5] = {
                static_cast<int32_t>(rng.below(60)) - 30,
                static_cast<int32_t>(rng.below(8000)) - 4000,
                static_cast<int32_t>(rng.below(1000000)) - 500000,
                static_cast<int32_t>(rng.below(120000000)) - 60000000,
                static_cast<int32_t>(rng.next()),
            };
            for (int32_t value : i32Choices) {
                body.u8(WasmEnc::opI32Const);
                body.s32(value);
                body.u8(WasmEnc::opLocalSet);
                body.u32(2 + rng.below(200));
            }

            // Varied 1..10-byte signed 64-bit immediates (including extreme 9- and 10-byte encodings).
            uint64_t rHi = rng.next();
            uint64_t rLo = rng.next();
            int64_t i64Choices[6] = {
                static_cast<int64_t>(rng.below(60)) - 30,
                static_cast<int64_t>(rng.below(8000)) - 4000,
                static_cast<int64_t>(rng.next()) - (1LL << 31),
                static_cast<int64_t>((rHi << 16) | (rLo & 0xffffu)),
                static_cast<int64_t>((rHi << 32) | rLo),
                -static_cast<int64_t>(((rHi | 0x40000000ULL) << 32) | rLo),
            };
            for (int64_t value : i64Choices) {
                body.u8(WasmEnc::opI64Const);
                body.s64(value);
                body.u8(WasmEnc::opLocalSet);
                body.u32(202 + rng.below(200));
            }

            // Loads and stores with 1..5-byte offsets.
            uint32_t offsets[4] = { rng.below(64), 128 + rng.below(16000), 16384 + rng.below(1000000), 0x10000000u + rng.below(0x10000000u) };
            for (uint32_t offset : offsets) {
                body.u8(WasmEnc::opLocalGet);
                body.u32(2 + rng.below(200));
                body.u8(WasmEnc::opI32Load);
                body.u32(2);
                body.u32(offset);
                body.u8(WasmEnc::opLocalGet);
                body.u32(2 + rng.below(200));
                body.u8(WasmEnc::opI32Add);
                body.u8(WasmEnc::opLocalSet);
                body.u32(2 + rng.below(200));
            }
        }
        body.u8(WasmEnc::opLocalGet);
        body.u32(202 + (f % 200));
        code.funcBody({ { 200, WasmEnc::typeI32 }, { 200, WasmEnc::typeI64 } }, body.take());
    }
    mod.section(WasmEnc::sectionCode, code.take());
    return { mod.take() };
}

// 2. SmallModules: 2,000 tiny distinct valid Wasm modules (~70-110 bytes each).
static std::vector<Bytes> generateSmallModules()
{
    PRNG rng(202);
    static constexpr size_t moduleCount = 2000;
    std::vector<Bytes> modules;
    modules.reserve(moduleCount);

    for (size_t i = 0; i < moduleCount; ++i) {
        Builder mod;
        mod.header();

        bool usesI64 = i & 1;
        uint8_t valType = usesI64 ? WasmEnc::typeI64 : WasmEnc::typeI32;

        Builder types;
        types.u32(1);
        types.funcType({ valType, valType }, { valType });
        mod.section(WasmEnc::sectionType, types.take());

        Builder funcs;
        funcs.u32(1);
        funcs.u32(0);
        mod.section(WasmEnc::sectionFunction, funcs.take());

        Builder exps;
        exps.u32(1);
        exps.str("f" + std::to_string(i));
        exps.u8(WasmEnc::extFunc);
        exps.u32(0);
        mod.section(WasmEnc::sectionExport, exps.take());

        Builder body;
        body.u8(WasmEnc::opLocalGet);
        body.u32(0);
        body.u8(WasmEnc::opLocalGet);
        body.u32(1);
        if (usesI64) {
            body.u8(WasmEnc::opI64Add);
            body.u8(WasmEnc::opI64Const);
            body.s64(static_cast<int64_t>(rng.below(100000)));
            body.u8(WasmEnc::opI64Xor);
        } else {
            body.u8(WasmEnc::opI32Add);
            body.u8(WasmEnc::opI32Const);
            body.s32(static_cast<int32_t>(rng.below(100000)));
            body.u8(WasmEnc::opI32Xor);
        }

        Builder code;
        code.u32(1);
        code.funcBody({ }, body.take());
        mod.section(WasmEnc::sectionCode, code.take());

        modules.push_back(mod.take());
    }
    return modules;
}

// 3. LargeModuleSections: ~1 MB valid module exercising every SectionParser::parse* path.
static std::vector<Bytes> generateLargeModuleSections()
{
    PRNG rng(303);
    Builder mod;
    mod.header();

    // Type section: 64 distinct function signatures.
    static constexpr uint32_t typeCount = 64;
    Builder types;
    types.u32(typeCount);
    types.funcType({ }, { }); // type 0: () -> () for start function
    for (uint32_t i = 1; i < typeCount; ++i) {
        std::vector<uint8_t> params;
        uint32_t paramCount = 1 + (i % 6);
        for (uint32_t p = 0; p < paramCount; ++p) {
            static constexpr uint8_t scalarTypes[4] = { WasmEnc::typeI32, WasmEnc::typeI64, WasmEnc::typeF32, WasmEnc::typeF64 };
            params.push_back(scalarTypes[(i + p) & 3]);
        }
        types.funcType(params, { WasmEnc::typeI32 });
    }
    mod.section(WasmEnc::sectionType, types.take());

    // Import section: 200 function imports + 2 table imports + 54 global imports = 256 imports.
    static constexpr uint32_t importedFuncs = 200;
    static constexpr uint32_t importedTables = 2;
    static constexpr uint32_t importedGlobals = 54;
    Builder imports;
    imports.u32(importedFuncs + importedTables + importedGlobals);
    for (uint32_t i = 0; i < importedFuncs; ++i) {
        imports.str("env");
        imports.str("imp_fn_" + std::to_string(i));
        imports.u8(WasmEnc::extFunc);
        imports.u32(1 + (i % (typeCount - 1)));
    }
    for (uint32_t i = 0; i < importedTables; ++i) {
        imports.str("env");
        imports.str("imp_tbl_" + std::to_string(i));
        imports.u8(WasmEnc::extTable);
        imports.u8(WasmEnc::typeFuncRef);
        imports.u8(0x01); // has max
        imports.u32(64);
        imports.u32(1024);
    }
    for (uint32_t i = 0; i < importedGlobals; ++i) {
        imports.str("env");
        imports.str("imp_glb_" + std::to_string(i));
        imports.u8(WasmEnc::extGlobal);
        imports.u8((i & 1) ? WasmEnc::typeI64 : WasmEnc::typeI32);
        imports.u8(0x00); // immutable
    }
    mod.section(WasmEnc::sectionImport, imports.take());

    // Function section: 1,024 internal functions (index 0 is start func with type 0).
    static constexpr uint32_t internalFuncs = 1024;
    Builder funcs;
    funcs.u32(internalFuncs);
    funcs.u32(0);
    for (uint32_t i = 1; i < internalFuncs; ++i)
        funcs.u32(1 + (i % (typeCount - 1)));
    mod.section(WasmEnc::sectionFunction, funcs.take());

    // Table section: 8 internal tables.
    static constexpr uint32_t internalTables = 8;
    Builder tables;
    tables.u32(internalTables);
    for (uint32_t i = 0; i < internalTables; ++i) {
        tables.u8((i & 1) ? WasmEnc::typeExternRef : WasmEnc::typeFuncRef);
        tables.u8(0x01);
        tables.u32(32);
        tables.u32(2048);
    }
    mod.section(WasmEnc::sectionTable, tables.take());

    // Memory section: 1 memory.
    Builder mems;
    mems.u32(1);
    mems.u8(0x01);
    mems.u32(16);
    mems.u32(256);
    mod.section(WasmEnc::sectionMemory, mems.take());

    // Global section: 512 globals with scalar and extended const expressions.
    static constexpr uint32_t internalGlobals = 512;
    Builder globals;
    globals.u32(internalGlobals);
    for (uint32_t i = 0; i < internalGlobals; ++i) {
        bool isI64 = i & 1;
        globals.u8(isI64 ? WasmEnc::typeI64 : WasmEnc::typeI32);
        globals.u8((i & 2) ? 0x01 : 0x00);
        if (isI64) {
            globals.u8(WasmEnc::opI64Const);
            globals.s64(static_cast<int64_t>(i * 17 + 3));
            globals.u8(WasmEnc::opI64Const);
            globals.s64(static_cast<int64_t>(rng.below(10000)));
            globals.u8(WasmEnc::opI64Add);
        } else {
            globals.u8(WasmEnc::opI32Const);
            globals.s32(static_cast<int32_t>(i * 13 + 7));
            globals.u8(WasmEnc::opI32Const);
            globals.s32(static_cast<int32_t>(rng.below(10000)));
            globals.u8(WasmEnc::opI32Add);
        }
        globals.u8(WasmEnc::opEnd);
    }
    mod.section(WasmEnc::sectionGlobal, globals.take());

    // Export section: 1,024 exports (functions, tables, memory, globals).
    static constexpr uint32_t exportCount = 1024;
    Builder exps;
    exps.u32(exportCount);
    exps.str("memory");
    exps.u8(WasmEnc::extMemory);
    exps.u32(0);
    for (uint32_t i = 1; i < exportCount; ++i) {
        if (i < 800) {
            exps.str("exp_fn_" + std::to_string(i));
            exps.u8(WasmEnc::extFunc);
            exps.u32(importedFuncs + (i % internalFuncs));
        } else if (i < 808) {
            exps.str("exp_tbl_" + std::to_string(i));
            exps.u8(WasmEnc::extTable);
            exps.u32(i - 800);
        } else {
            exps.str("exp_glb_" + std::to_string(i));
            exps.u8(WasmEnc::extGlobal);
            exps.u32(importedGlobals + ((i - 808) % internalGlobals));
        }
    }
    mod.section(WasmEnc::sectionExport, exps.take());

    // Start section: points to first internal function (type 0: () -> ()).
    Builder start;
    start.u32(importedFuncs);
    mod.section(WasmEnc::sectionStart, start.take());

    // Element section: 128 active and passive element segments.
    static constexpr uint32_t elemCount = 128;
    Builder elems;
    elems.u32(elemCount);
    for (uint32_t i = 0; i < elemCount; ++i) {
        if (i & 1) {
            // Passive funcref segment (flags = 1, elemkind = 0x00).
            elems.u32(1);
            elems.u8(0x00);
        } else {
            // Active segment for table 0 (flags = 0, i32 offset const-expr).
            elems.u32(0);
            elems.u8(WasmEnc::opI32Const);
            elems.s32(static_cast<int32_t>((i / 2) * 8));
            elems.u8(WasmEnc::opEnd);
        }
        elems.u32(8);
        for (uint32_t k = 0; k < 8; ++k)
            elems.u32(importedFuncs + ((i * 8 + k) % internalFuncs));
    }
    mod.section(WasmEnc::sectionElement, elems.take());

    // DataCount section (must precede Code section).
    static constexpr uint32_t dataCount = 256;
    Builder dc;
    dc.u32(dataCount);
    mod.section(WasmEnc::sectionDataCount, dc.take());

    // Code section: 1,024 function bodies.
    Builder code;
    code.u32(internalFuncs);
    code.funcBody({ }, { WasmEnc::opNop }); // start function
    for (uint32_t i = 1; i < internalFuncs; ++i) {
        Builder body;
        body.u8(WasmEnc::opI32Const);
        body.s32(static_cast<int32_t>(i));
        body.u8(WasmEnc::opGlobalGet);
        body.u32(importedGlobals + ((i * 2) % internalGlobals));
        body.u8(WasmEnc::opI32Add);
        code.funcBody({ }, body.take());
    }
    mod.section(WasmEnc::sectionCode, code.take());

    // Data section: 256 active and passive data segments (~800 KB total payload).
    Builder data;
    data.u32(dataCount);
    Bytes payloadChunk(3072);
    for (uint32_t i = 0; i < dataCount; ++i) {
        if (i & 1)
            data.u32(1); // passive
        else {
            data.u32(0); // active, memory 0
            data.u8(WasmEnc::opI32Const);
            data.s32(static_cast<int32_t>((i / 2) * 3072));
            data.u8(WasmEnc::opEnd);
        }
        for (size_t b = 0; b < payloadChunk.size(); ++b)
            payloadChunk[b] = static_cast<uint8_t>((rng.next() >> 16) & 0xffu);
        data.u32(static_cast<uint32_t>(payloadChunk.size()));
        data.bytes(payloadChunk);
    }
    mod.section(WasmEnc::sectionData, data.take());

    return { mod.take() };
}

// 4. ComplexGCTypes: large Type section with recursive type groups, sub/sub final chains (depth 16),
// structs with packed/ref fields, arrays, and duplicate canonicalization groups.
static std::vector<Bytes> generateComplexGCTypes()
{
    PRNG rng(404);
    Builder mod;
    mod.header();

    // Build top-level type entries:
    // - 160 hierarchy chains (each 16 deep = 2,560 types) with sub / sub final structs.
    // - 400 recursive groups (each 4 mutually-referential types = 1,600 types), half unique and half duplicates
    //   to exercise canonicalization deduplication.
    // - 1 final function type () -> () for an exported function.
    static constexpr uint32_t hierarchyChains = 160;
    static constexpr uint32_t chainDepth = 16;
    static constexpr uint32_t recGroupCount = 400;
    static constexpr uint32_t topLevelEntries = hierarchyChains * chainDepth + recGroupCount + 1;

    Builder types;
    types.u32(topLevelEntries);

    uint32_t nextTypeIndex = 0;

    // Subtype hierarchy chains of depth 16: each level adds one field (packed i8/i16, scalar, or self/parent ref).
    for (uint32_t chain = 0; chain < hierarchyChains; ++chain) {
        uint32_t baseIndex = nextTypeIndex;
        std::vector<std::pair<uint8_t, uint8_t>> accumulatedFields;
        accumulatedFields.reserve(chainDepth + 2);
        accumulatedFields.push_back({ WasmEnc::typeI32, 0 });
        accumulatedFields.push_back({ WasmEnc::typeI8, 1 });

        for (uint32_t depth = 0; depth < chainDepth; ++depth) {
            bool isFinal = (depth + 1 == chainDepth);
            types.u8(isFinal ? WasmEnc::typeSubFinal : WasmEnc::typeSub);
            if (!depth)
                types.u32(0);
            else {
                types.u32(1);
                types.u32(baseIndex + depth - 1);
            }

            if (depth > 0) {
                static constexpr uint8_t fieldKinds[6] = {
                    WasmEnc::typeI32, WasmEnc::typeI64, WasmEnc::typeF32,
                    WasmEnc::typeF64, WasmEnc::typeI8, WasmEnc::typeI16
                };
                uint8_t kind = fieldKinds[(chain + depth + rng.below(6)) % 6];
                uint8_t mut = (depth & 1) ? 1 : 0;
                accumulatedFields.push_back({ kind, mut });
            }

            types.u8(WasmEnc::typeStruct);
            types.u32(static_cast<uint32_t>(accumulatedFields.size()));
            for (const auto& field : accumulatedFields) {
                types.u8(field.first);
                types.u8(field.second);
            }
            ++nextTypeIndex;
        }
    }

    // Recursive groups: 4 mutually referencing types per group (node struct, array of nodes, edge struct, func).
    // Even groups are unique (varied field count), odd groups repeat the canonical shape of group (g % 8) for dedup.
    for (uint32_t g = 0; g < recGroupCount; ++g) {
        uint32_t groupBase = nextTypeIndex;
        uint32_t extraFields = (g & 1) ? (g % 8) : (1 + (g % 12));

        types.u8(WasmEnc::typeRec);
        types.u32(4);

        // [groupBase + 0]: sub struct { i32, i16 (mut), (ref null groupBase+1), ...extraFields }
        types.u8(WasmEnc::typeSub);
        types.u32(0);
        types.u8(WasmEnc::typeStruct);
        types.u32(3 + extraFields);
        types.u8(WasmEnc::typeI32);
        types.u8(0);
        types.u8(WasmEnc::typeI16);
        types.u8(1);
        types.u8(WasmEnc::typeRefNull);
        types.s32(static_cast<int32_t>(groupBase + 1));
        types.u8(1);
        for (uint32_t e = 0; e < extraFields; ++e) {
            types.u8((e & 1) ? WasmEnc::typeI64 : WasmEnc::typeI8);
            types.u8(0);
        }

        // [groupBase + 1]: array (mut (ref null groupBase+0))
        types.u8(WasmEnc::typeArray);
        types.u8(WasmEnc::typeRefNull);
        types.s32(static_cast<int32_t>(groupBase));
        types.u8(1);

        // [groupBase + 2]: sub final [groupBase+0] struct { same fields + (ref null groupBase+2) }
        types.u8(WasmEnc::typeSubFinal);
        types.u32(1);
        types.u32(groupBase);
        types.u8(WasmEnc::typeStruct);
        types.u32(4 + extraFields);
        types.u8(WasmEnc::typeI32);
        types.u8(0);
        types.u8(WasmEnc::typeI16);
        types.u8(1);
        types.u8(WasmEnc::typeRefNull);
        types.s32(static_cast<int32_t>(groupBase + 1));
        types.u8(1);
        for (uint32_t e = 0; e < extraFields; ++e) {
            types.u8((e & 1) ? WasmEnc::typeI64 : WasmEnc::typeI8);
            types.u8(0);
        }
        types.u8(WasmEnc::typeRefNull);
        types.s32(static_cast<int32_t>(groupBase + 2));
        types.u8(0);

        // [groupBase + 3]: func ((ref null groupBase+0)) -> ((ref null groupBase+1))
        types.u8(WasmEnc::typeFunc);
        types.u32(1);
        types.u8(WasmEnc::typeRefNull);
        types.s32(static_cast<int32_t>(groupBase));
        types.u32(1);
        types.u8(WasmEnc::typeRefNull);
        types.s32(static_cast<int32_t>(groupBase + 1));

        nextTypeIndex += 4;
    }

    uint32_t entryFuncType = nextTypeIndex++;
    types.funcType({ }, { });
    mod.section(WasmEnc::sectionType, types.take());

    Builder funcs;
    funcs.u32(1);
    funcs.u32(entryFuncType);
    mod.section(WasmEnc::sectionFunction, funcs.take());

    Builder exps;
    exps.u32(1);
    exps.str("noop");
    exps.u8(WasmEnc::extFunc);
    exps.u32(0);
    mod.section(WasmEnc::sectionExport, exps.take());

    Builder code;
    code.u32(1);
    code.funcBody({ }, { WasmEnc::opNop });
    mod.section(WasmEnc::sectionCode, code.take());

    return { mod.take() };
}

// 5. LargeFunctionScalar: ~512 KB total bytecode across 8 large functions with deep structured control flow,
// locals, scalar arithmetic, memory loads/stores, direct calls, and call_indirect.
static std::vector<Bytes> generateLargeFunctionScalar()
{
    PRNG rng(505);
    Builder mod;
    mod.header();

    Builder types;
    types.u32(2);
    types.funcType({ WasmEnc::typeI32, WasmEnc::typeI32 }, { WasmEnc::typeI32 });
    types.funcType({ WasmEnc::typeI32, WasmEnc::typeI64, WasmEnc::typeF64 }, { WasmEnc::typeI32 });
    mod.section(WasmEnc::sectionType, types.take());

    static constexpr uint32_t helperFuncs = 4;
    static constexpr uint32_t mainFuncs = 8;
    Builder funcs;
    funcs.u32(helperFuncs + mainFuncs);
    for (uint32_t i = 0; i < helperFuncs; ++i)
        funcs.u32(0);
    for (uint32_t i = 0; i < mainFuncs; ++i)
        funcs.u32(1);
    mod.section(WasmEnc::sectionFunction, funcs.take());

    Builder tables;
    tables.u32(1);
    tables.u8(WasmEnc::typeFuncRef);
    tables.u8(0x00);
    tables.u32(helperFuncs);
    mod.section(WasmEnc::sectionTable, tables.take());

    Builder mems;
    mems.u32(1);
    mems.u8(0x00);
    mems.u32(4);
    mod.section(WasmEnc::sectionMemory, mems.take());

    Builder globals;
    globals.u32(2);
    globals.u8(WasmEnc::typeI32);
    globals.u8(0x01);
    globals.u8(WasmEnc::opI32Const);
    globals.s32(42);
    globals.u8(WasmEnc::opEnd);
    globals.u8(WasmEnc::typeI64);
    globals.u8(0x01);
    globals.u8(WasmEnc::opI64Const);
    globals.s64(100);
    globals.u8(WasmEnc::opEnd);
    mod.section(WasmEnc::sectionGlobal, globals.take());

    Builder exps;
    exps.u32(1);
    exps.str("compute");
    exps.u8(WasmEnc::extFunc);
    exps.u32(helperFuncs);
    mod.section(WasmEnc::sectionExport, exps.take());

    Builder elems;
    elems.u32(1);
    elems.u32(0);
    elems.u8(WasmEnc::opI32Const);
    elems.s32(0);
    elems.u8(WasmEnc::opEnd);
    elems.u32(helperFuncs);
    for (uint32_t i = 0; i < helperFuncs; ++i)
        elems.u32(i);
    mod.section(WasmEnc::sectionElement, elems.take());

    Builder code;
    code.u32(helperFuncs + mainFuncs);
    for (uint32_t i = 0; i < helperFuncs; ++i) {
        Builder body;
        body.u8(WasmEnc::opLocalGet);
        body.u32(0);
        body.u8(WasmEnc::opLocalGet);
        body.u32(1);
        body.u8((i & 1) ? WasmEnc::opI32Add : WasmEnc::opI32Xor);
        code.funcBody({ }, body.take());
    }

    // Params: local 0 = i32, local 1 = i64, local 2 = f64.
    // Extra locals: 3..10 = i32 (8), 11..14 = i64 (4), 15..18 = f64 (4).
    for (uint32_t f = 0; f < mainFuncs; ++f) {
        Builder body;
        static constexpr size_t targetFuncBytes = 64 * 1024;
        while (body.size() < targetFuncBytes) {
            // Nested block + loop + if/else + br_table + arithmetic + memory + calls.
            body.u8(WasmEnc::opBlock);
            body.u8(WasmEnc::typeVoid);
            body.u8(WasmEnc::opLoop);
            body.u8(WasmEnc::typeVoid);

            // Scalar i32 arithmetic & locals.
            for (uint32_t k = 0; k < 6; ++k) {
                uint32_t dst = 3 + (k % 8);
                body.u8(WasmEnc::opLocalGet);
                body.u32(3 + rng.below(8));
                body.u8(WasmEnc::opLocalGet);
                body.u32(0);
                static constexpr uint8_t i32BinOps[6] = {
                    WasmEnc::opI32Add, WasmEnc::opI32Sub, WasmEnc::opI32Mul,
                    WasmEnc::opI32Xor, WasmEnc::opI32Shl, WasmEnc::opI32Rotl
                };
                body.u8(i32BinOps[(k + rng.below(6)) % 6]);
                body.u8(WasmEnc::opLocalTee);
                body.u32(dst);
                body.u8(WasmEnc::opI32Const);
                body.s32(static_cast<int32_t>(rng.below(1024)));
                body.u8(WasmEnc::opI32Or);
                body.u8(WasmEnc::opLocalSet);
                body.u32(dst);
            }

            // i64 & f64 arithmetic + conversions.
            body.u8(WasmEnc::opLocalGet);
            body.u32(1);
            body.u8(WasmEnc::opLocalGet);
            body.u32(3);
            body.u8(WasmEnc::opI64ExtendI32S);
            body.u8(WasmEnc::opI64Add);
            body.u8(WasmEnc::opLocalTee);
            body.u32(11);
            body.u8(WasmEnc::opI32WrapI64);
            body.u8(WasmEnc::opF64ConvertI32S);
            body.u8(WasmEnc::opLocalGet);
            body.u32(2);
            body.u8(WasmEnc::opF64Mul);
            body.u8(WasmEnc::opF64Const);
            body.f64(1.25);
            body.u8(WasmEnc::opF64Add);
            body.u8(WasmEnc::opLocalSet);
            body.u32(15);

            // Memory load & store.
            body.u8(WasmEnc::opLocalGet);
            body.u32(3);
            body.u8(WasmEnc::opI32Const);
            body.s32(255);
            body.u8(WasmEnc::opI32And);
            body.u8(WasmEnc::opLocalGet);
            body.u32(4);
            body.u8(WasmEnc::opI32Load);
            body.u32(2);
            body.u32(rng.below(64) * 4);
            body.u8(WasmEnc::opI32Store);
            body.u32(2);
            body.u32(rng.below(64) * 4);

            // Direct call & call_indirect.
            body.u8(WasmEnc::opLocalGet);
            body.u32(3);
            body.u8(WasmEnc::opLocalGet);
            body.u32(4);
            body.u8(WasmEnc::opCall);
            body.u32(rng.below(helperFuncs));
            body.u8(WasmEnc::opLocalGet);
            body.u32(5);
            body.u8(WasmEnc::opLocalGet);
            body.u32(6);
            body.u8(WasmEnc::opI32Const);
            body.s32(3);
            body.u8(WasmEnc::opI32And);
            body.u8(WasmEnc::opCallIndirect);
            body.u32(0);
            body.u32(0);
            body.u8(WasmEnc::opLocalSet);
            body.u32(5);

            // If / else with br_table inside nested blocks.
            body.u8(WasmEnc::opLocalGet);
            body.u32(3);
            body.u8(WasmEnc::opI32Const);
            body.s32(0);
            body.u8(WasmEnc::opI32LtS);
            body.u8(WasmEnc::opIf);
            body.u8(WasmEnc::typeVoid);
            body.u8(WasmEnc::opBlock);
            body.u8(WasmEnc::typeVoid);
            body.u8(WasmEnc::opBlock);
            body.u8(WasmEnc::typeVoid);
            body.u8(WasmEnc::opLocalGet);
            body.u32(4);
            body.u8(WasmEnc::opBrTable);
            body.u32(16);
            for (uint32_t t = 0; t < 16; ++t)
                body.u32(t % 3);
            body.u32(0);
            body.u8(WasmEnc::opEnd);
            body.u8(WasmEnc::opEnd);
            body.u8(WasmEnc::opElse);
            body.u8(WasmEnc::opLocalGet);
            body.u32(5);
            body.u8(WasmEnc::opGlobalSet);
            body.u32(0);
            body.u8(WasmEnc::opEnd);

            // Loop backedge.
            body.u8(WasmEnc::opLocalGet);
            body.u32(0);
            body.u8(WasmEnc::opI32Const);
            body.s32(1);
            body.u8(WasmEnc::opI32Sub);
            body.u8(WasmEnc::opLocalTee);
            body.u32(0);
            body.u8(WasmEnc::opI32Eqz);
            body.u8(WasmEnc::opBrIf);
            body.u32(1); // break outer block
            body.u8(WasmEnc::opBr);
            body.u32(0); // continue loop

            body.u8(WasmEnc::opEnd); // end loop
            body.u8(WasmEnc::opEnd); // end block
        }

        body.u8(WasmEnc::opLocalGet);
        body.u32(3);
        body.u8(WasmEnc::opGlobalGet);
        body.u32(0);
        body.u8(WasmEnc::opI32Add);
        code.funcBody({ { 8, WasmEnc::typeI32 }, { 4, WasmEnc::typeI64 }, { 4, WasmEnc::typeF64 } }, body.take());
    }
    mod.section(WasmEnc::sectionCode, code.take());

    return { mod.take() };
}

// 6. SIMDAndAtomics: ~512 KB valid module dense with 0xFD SIMD (including relaxed SIMD) and 0xFE atomic ops.
static std::vector<Bytes> generateSIMDAndAtomics()
{
    PRNG rng(606);
    Builder mod;
    mod.header();

    Builder types;
    types.u32(1);
    types.funcType({ WasmEnc::typeI32 }, { WasmEnc::typeI32 });
    mod.section(WasmEnc::sectionType, types.take());

    static constexpr uint32_t funcCount = 8;
    Builder funcs;
    funcs.u32(funcCount);
    for (uint32_t i = 0; i < funcCount; ++i)
        funcs.u32(0);
    mod.section(WasmEnc::sectionFunction, funcs.take());

    // Shared memory (flags = 0x03: hasMax | isShared, min = 4, max = 16).
    Builder mems;
    mems.u32(1);
    mems.u8(0x03);
    mems.u32(4);
    mems.u32(16);
    mod.section(WasmEnc::sectionMemory, mems.take());

    Builder exps;
    exps.u32(1);
    exps.str("simd_atomic");
    exps.u8(WasmEnc::extFunc);
    exps.u32(0);
    mod.section(WasmEnc::sectionExport, exps.take());

    // Locals: 0 = i32 param, 1..4 = v128, 5..6 = i64.
    Builder code;
    code.u32(funcCount);
    for (uint32_t f = 0; f < funcCount; ++f) {
        Builder body;
        static constexpr size_t targetFuncBytes = 64 * 1024;
        while (body.size() < targetFuncBytes) {
            // v128.const (0x0c) + 16 immediate bytes.
            body.simdOp(0x0c);
            for (uint32_t b = 0; b < 16; ++b)
                body.u8(static_cast<uint8_t>(rng.next() & 0xffu));
            body.u8(WasmEnc::opLocalSet);
            body.u32(1);

            // v128.load (0x00).
            body.u8(WasmEnc::opLocalGet);
            body.u32(0);
            body.simdOp(0x00);
            body.u32(4);
            body.u32(rng.below(32) * 16);
            body.u8(WasmEnc::opLocalSet);
            body.u32(2);

            // i8x16.shuffle (0x0d) + 16 lane indices in 0..31.
            body.u8(WasmEnc::opLocalGet);
            body.u32(1);
            body.u8(WasmEnc::opLocalGet);
            body.u32(2);
            body.simdOp(0x0d);
            for (uint32_t lane = 0; lane < 16; ++lane)
                body.u8(static_cast<uint8_t>(rng.below(32)));
            body.u8(WasmEnc::opLocalSet);
            body.u32(3);

            // i8x16.swizzle (0x0e), i32x4.add (0xae), f32x4.mul (0xe6).
            body.u8(WasmEnc::opLocalGet);
            body.u32(3);
            body.u8(WasmEnc::opLocalGet);
            body.u32(1);
            body.simdOp(0x0e);
            body.u8(WasmEnc::opLocalGet);
            body.u32(2);
            body.simdOp(0xae);
            body.u8(WasmEnc::opLocalGet);
            body.u32(3);
            body.simdOp(0xe6);
            body.u8(WasmEnc::opLocalSet);
            body.u32(4);

            // Relaxed SIMD: f32x4.relaxed_madd (0x105) and i8x16.relaxed_swizzle (0x100).
            body.u8(WasmEnc::opLocalGet);
            body.u32(1);
            body.u8(WasmEnc::opLocalGet);
            body.u32(2);
            body.u8(WasmEnc::opLocalGet);
            body.u32(4);
            body.simdOp(0x105);
            body.u8(WasmEnc::opLocalGet);
            body.u32(3);
            body.simdOp(0x100);
            body.u8(WasmEnc::opLocalSet);
            body.u32(4);

            // i32x4.extract_lane (0x1b) + i32x4.replace_lane (0x1c).
            body.u8(WasmEnc::opLocalGet);
            body.u32(4);
            body.u8(WasmEnc::opLocalGet);
            body.u32(1);
            body.simdOp(0x1b);
            body.u8(static_cast<uint8_t>(rng.below(4)));
            body.simdOp(0x1c);
            body.u8(static_cast<uint8_t>(rng.below(4)));
            body.u8(WasmEnc::opLocalSet);
            body.u32(4);

            // v128.load32_lane (0x56) and v128.store32_lane (0x5a).
            body.u8(WasmEnc::opLocalGet);
            body.u32(0);
            body.u8(WasmEnc::opLocalGet);
            body.u32(4);
            body.simdOp(0x56);
            body.u32(2);
            body.u32(rng.below(64) * 4);
            body.u8(static_cast<uint8_t>(rng.below(4)));
            body.u8(WasmEnc::opLocalSet);
            body.u32(4);

            body.u8(WasmEnc::opLocalGet);
            body.u32(0);
            body.u8(WasmEnc::opLocalGet);
            body.u32(4);
            body.simdOp(0x5a);
            body.u32(2);
            body.u32(rng.below(64) * 4);
            body.u8(static_cast<uint8_t>(rng.below(4)));

            // v128.store (0x0b).
            body.u8(WasmEnc::opLocalGet);
            body.u32(0);
            body.u8(WasmEnc::opLocalGet);
            body.u32(4);
            body.simdOp(0x0b);
            body.u32(4);
            body.u32(rng.below(32) * 16);

            // Atomic RMW ops: i32.atomic.rmw.add (30), sub (37), and (44), cmpxchg (72).
            body.u8(WasmEnc::opLocalGet);
            body.u32(0);
            body.u8(WasmEnc::opI32Const);
            body.s32(1);
            body.atomicOp(30);
            body.u32(2);
            body.u32(rng.below(64) * 4);
            body.u8(WasmEnc::opDrop);

            body.u8(WasmEnc::opLocalGet);
            body.u32(0);
            body.u8(WasmEnc::opI32Const);
            body.s32(1);
            body.atomicOp(37);
            body.u32(2);
            body.u32(rng.below(64) * 4);
            body.u8(WasmEnc::opDrop);

            body.u8(WasmEnc::opLocalGet);
            body.u32(0);
            body.u8(WasmEnc::opI32Const);
            body.s32(0xff);
            body.atomicOp(44);
            body.u32(2);
            body.u32(rng.below(64) * 4);
            body.u8(WasmEnc::opDrop);

            body.u8(WasmEnc::opLocalGet);
            body.u32(0);
            body.u8(WasmEnc::opI32Const);
            body.s32(0);
            body.u8(WasmEnc::opI32Const);
            body.s32(1);
            body.atomicOp(72);
            body.u32(2);
            body.u32(rng.below(64) * 4);
            body.u8(WasmEnc::opDrop);

            // i64.atomic.rmw.add (31).
            body.u8(WasmEnc::opLocalGet);
            body.u32(0);
            body.u8(WasmEnc::opI64Const);
            body.s64(1);
            body.atomicOp(31);
            body.u32(3);
            body.u32(rng.below(32) * 8);
            body.u8(WasmEnc::opLocalSet);
            body.u32(5);

            // memory.atomic.wait32 (1), memory.atomic.notify (0), atomic.fence (3).
            body.u8(WasmEnc::opLocalGet);
            body.u32(0);
            body.u8(WasmEnc::opI32Const);
            body.s32(0);
            body.u8(WasmEnc::opLocalGet);
            body.u32(5);
            body.atomicOp(1);
            body.u32(2);
            body.u32(0);
            body.u8(WasmEnc::opDrop);

            body.u8(WasmEnc::opLocalGet);
            body.u32(0);
            body.u8(WasmEnc::opI32Const);
            body.s32(1);
            body.atomicOp(0);
            body.u32(2);
            body.u32(0);
            body.u8(WasmEnc::opDrop);

            body.atomicOp(3);
            body.u8(0x00);
        }

        body.u8(WasmEnc::opLocalGet);
        body.u32(4);
        body.simdOp(0x1b);
        body.u8(0);
        code.funcBody({ { 4, WasmEnc::typeV128 }, { 2, WasmEnc::typeI64 } }, body.take());
    }
    mod.section(WasmEnc::sectionCode, code.take());

    return { mod.take() };
}

// 7. GCAndEHFunction: two valid modules (~256 KB each) covering 0xFB GC ops, modern try_table EH (module 0),
// legacy try/catch EH (module 1), and unreachable-code polymorphic tails.
static Bytes generateGCAndEHModule(uint32_t seed, bool modernEH)
{
    PRNG rng(seed);
    Builder mod;
    mod.header();

    // Types:
    // 0: sub struct { i32 (mut), i16 (mut) }
    // 1: sub final [0] struct { i32 (mut), i16 (mut), i64 (mut) }
    // 2: array (mut i32)
    // 3: func (i32) -> ()   (exception tag 0)
    // 4: func () -> ()      (exception tag 1)
    // 5: func (i32) -> (i32) (benchmark functions)
    Builder types;
    types.u32(6);

    // Type 0: base struct.
    types.u8(WasmEnc::typeSub);
    types.u32(0);
    types.u8(WasmEnc::typeStruct);
    types.u32(2);
    types.u8(WasmEnc::typeI32);
    types.u8(1);
    types.u8(WasmEnc::typeI16);
    types.u8(1);

    // Type 1: derived struct.
    types.u8(WasmEnc::typeSubFinal);
    types.u32(1);
    types.u32(0);
    types.u8(WasmEnc::typeStruct);
    types.u32(3);
    types.u8(WasmEnc::typeI32);
    types.u8(1);
    types.u8(WasmEnc::typeI16);
    types.u8(1);
    types.u8(WasmEnc::typeI64);
    types.u8(1);

    // Type 2: mutable i32 array.
    types.u8(WasmEnc::typeArray);
    types.u8(WasmEnc::typeI32);
    types.u8(1);

    // Type 3: (i32) -> ()
    types.funcType({ WasmEnc::typeI32 }, { });
    // Type 4: () -> ()
    types.funcType({ }, { });
    // Type 5: (i32) -> (i32)
    types.funcType({ WasmEnc::typeI32 }, { WasmEnc::typeI32 });

    mod.section(WasmEnc::sectionType, types.take());

    static constexpr uint32_t funcCount = 4;
    Builder funcs;
    funcs.u32(funcCount);
    for (uint32_t i = 0; i < funcCount; ++i)
        funcs.u32(5);
    mod.section(WasmEnc::sectionFunction, funcs.take());

    // Exception section (ID 13, ordering 6: after Memory, before Global/Export).
    Builder exns;
    exns.u32(2);
    exns.u8(0x00);
    exns.u32(3); // tag 0: (i32) -> ()
    exns.u8(0x00);
    exns.u32(4); // tag 1: () -> ()
    mod.section(WasmEnc::sectionException, exns.take());

    Builder exps;
    exps.u32(1);
    exps.str(modernEH ? "gc_modern_eh" : "gc_legacy_eh");
    exps.u8(WasmEnc::extFunc);
    exps.u32(0);
    mod.section(WasmEnc::sectionExport, exps.take());

    // Locals: 0 = i32 param, 1 = anyref, 2 = (ref null 0) [structref-like], 3 = (ref null 2) [array], 4 = i31ref.
    // Note: use abstract nullable ref types (anyref, eqref, i31ref, arrayref) plus concrete nullable refs via local decls.
    Builder code;
    code.u32(funcCount);
    for (uint32_t f = 0; f < funcCount; ++f) {
        Builder body;
        static constexpr size_t targetFuncBytes = 64 * 1024;
        while (body.size() < targetFuncBytes) {
            // struct.new (0), struct.get (2), struct.get_s (3), struct.set (5).
            body.u8(WasmEnc::opLocalGet);
            body.u32(0);
            body.u8(WasmEnc::opI32Const);
            body.s32(static_cast<int32_t>(rng.below(1000)));
            body.u8(WasmEnc::opI64Const);
            body.s64(static_cast<int64_t>(rng.below(10000)));
            body.gcOp(0); // struct.new 1
            body.u32(1);
            body.u8(WasmEnc::opLocalTee);
            body.u32(1); // local 1 is anyref
            body.gcOp(22); // ref.cast 1 (non-null ref 1)
            body.s32(1);
            body.u8(WasmEnc::opLocalTee);
            body.u32(2); // local 2 is (ref null 0)
            body.gcOp(2); // struct.get 0, field 0
            body.u32(0);
            body.u32(0);
            body.u8(WasmEnc::opLocalGet);
            body.u32(2);
            body.gcOp(3); // struct.get_s 0, field 1 (packed i16)
            body.u32(0);
            body.u32(1);
            body.u8(WasmEnc::opI32Add);
            body.u8(WasmEnc::opLocalSet);
            body.u32(0);

            body.u8(WasmEnc::opLocalGet);
            body.u32(2);
            body.u8(WasmEnc::opLocalGet);
            body.u32(0);
            body.gcOp(5); // struct.set 0, field 0
            body.u32(0);
            body.u32(0);

            // array.new (6), array.new_default (7), array.get (11), array.set (14), array.len (15), array.copy (17).
            body.u8(WasmEnc::opLocalGet);
            body.u32(0);
            body.u8(WasmEnc::opI32Const);
            body.s32(8);
            body.gcOp(6); // array.new 2
            body.u32(2);
            body.u8(WasmEnc::opLocalSet);
            body.u32(3);

            body.u8(WasmEnc::opLocalGet);
            body.u32(3);
            body.u8(WasmEnc::opI32Const);
            body.s32(0);
            body.u8(WasmEnc::opLocalGet);
            body.u32(0);
            body.gcOp(14); // array.set 2
            body.u32(2);

            body.u8(WasmEnc::opLocalGet);
            body.u32(3);
            body.u8(WasmEnc::opI32Const);
            body.s32(0);
            body.gcOp(11); // array.get 2
            body.u32(2);
            body.u8(WasmEnc::opLocalGet);
            body.u32(3);
            body.gcOp(15); // array.len (no type_index immediate)
            body.u8(WasmEnc::opI32Add);
            body.u8(WasmEnc::opLocalSet);
            body.u32(0);

            body.u8(WasmEnc::opLocalGet);
            body.u32(3);
            body.u8(WasmEnc::opI32Const);
            body.s32(0);
            body.u8(WasmEnc::opI32Const);
            body.s32(4);
            body.gcOp(7); // array.new_default 2
            body.u32(2);
            body.u8(WasmEnc::opI32Const);
            body.s32(0);
            body.u8(WasmEnc::opI32Const);
            body.s32(4);
            body.gcOp(17); // array.copy 2, 2
            body.u32(2);
            body.u32(2);

            // ref.test (20), br_on_cast (24), ref.i31 (28), i31.get_s (29), i31.get_u (30).
            body.u8(WasmEnc::opLocalGet);
            body.u32(1);
            body.gcOp(20); // ref.test 1
            body.s32(1);
            body.u8(WasmEnc::opDrop);

            body.u8(WasmEnc::opBlock);
            body.u8(WasmEnc::typeVoid);
            body.u8(WasmEnc::opBlock);
            body.u8(WasmEnc::typeStructRef); // block result is structref
            body.u8(WasmEnc::opLocalGet);
            body.u32(1); // anyref (nullable)
            body.gcOp(24); // br_on_cast flags=0x03 (null->null) depth=0 anyref(0x6e) -> 0
            body.u8(0x03);
            body.u32(0);
            body.s32(-18); // heap type any (0x6e = -18 in signed 7-bit)
            body.s32(0); // heap type 0 (struct, subtype of structref)
            body.u8(WasmEnc::opDrop);
            body.u8(WasmEnc::opBr);
            body.u32(1);
            body.u8(WasmEnc::opEnd);
            body.u8(WasmEnc::opDrop);
            body.u8(WasmEnc::opEnd);

            body.u8(WasmEnc::opLocalGet);
            body.u32(0);
            body.gcOp(28); // ref.i31
            body.u8(WasmEnc::opLocalTee);
            body.u32(4);
            body.gcOp(29); // i31.get_s
            body.u8(WasmEnc::opLocalGet);
            body.u32(4);
            body.gcOp(30); // i31.get_u
            body.u8(WasmEnc::opI32Xor);
            body.u8(WasmEnc::opLocalSet);
            body.u32(0);

            // Exception handling block + unreachable polymorphic tail.
            if (modernEH) {
                // block (result i32)
                //   block (result exnref)
                //     try_table (result void) (catch 0 -> label 1, catch_all_ref -> label 0)
                //       local.get 0
                //       i32.eqz
                //       if
                //         local.get 0
                //         throw 0
                //         ;; unreachable polymorphic tail
                //         i32.add
                //         struct.new_default 0
                //         drop
                //       end
                //     end
                //     i32.const 1
                //     br 1
                //   end
                //   ;; exnref on stack
                //   if (param exnref) ... just throw_ref inside unreachable branch
                //   drop
                //   i32.const 0
                // end
                body.u8(WasmEnc::opBlock);
                body.u8(WasmEnc::typeI32);
                body.u8(WasmEnc::opBlock);
                body.u8(WasmEnc::typeExnRef);
                body.u8(WasmEnc::opTryTable);
                body.u8(WasmEnc::typeVoid);
                body.u32(2); // 2 catch clauses
                body.u8(0x00); // catch
                body.u32(0); // tag 0 (i32)
                body.u32(1); // outer block (result i32)
                body.u8(0x03); // catch_all_ref
                body.u32(0); // inner block (result exnref)
                body.u8(WasmEnc::opLocalGet);
                body.u32(0);
                body.u8(WasmEnc::opI32Eqz);
                body.u8(WasmEnc::opIf);
                body.u8(WasmEnc::typeVoid);
                body.u8(WasmEnc::opLocalGet);
                body.u32(0);
                body.u8(WasmEnc::opThrow);
                body.u32(0);
                // Unreachable polymorphic tail.
                body.u8(WasmEnc::opI32Add);
                body.gcOp(1); // struct.new_default 0
                body.u32(0);
                body.u8(WasmEnc::opDrop);
                body.u8(WasmEnc::opEnd); // end if
                body.u8(WasmEnc::opEnd); // end try_table
                body.u8(WasmEnc::opI32Const);
                body.s32(1);
                body.u8(WasmEnc::opBr);
                body.u32(1);
                body.u8(WasmEnc::opEnd); // end inner block (exnref on stack)
                body.u8(WasmEnc::opLocalGet);
                body.u32(0);
                body.u8(WasmEnc::opI32Eqz);
                body.u8(WasmEnc::opIf);
                body.u8(WasmEnc::typeVoid);
                body.u8(WasmEnc::opUnreachable);
                body.u8(WasmEnc::opThrowRef);
                body.u8(WasmEnc::opEnd);
                body.u8(WasmEnc::opDrop);
                body.u8(WasmEnc::opI32Const);
                body.s32(0);
                body.u8(WasmEnc::opEnd); // end outer block
                body.u8(WasmEnc::opLocalSet);
                body.u32(0);
            } else {
                // Legacy try / catch / catch_all / rethrow + unreachable tail.
                body.u8(WasmEnc::opTry);
                body.u8(WasmEnc::typeI32);
                body.u8(WasmEnc::opLocalGet);
                body.u32(0);
                body.u8(WasmEnc::opI32Eqz);
                body.u8(WasmEnc::opIf);
                body.u8(WasmEnc::typeVoid);
                body.u8(WasmEnc::opLocalGet);
                body.u32(0);
                body.u8(WasmEnc::opThrow);
                body.u32(0);
                body.u8(WasmEnc::opI32Mul);
                body.u8(WasmEnc::opDrop);
                body.u8(WasmEnc::opEnd);
                body.u8(WasmEnc::opLocalGet);
                body.u32(0);
                body.u8(WasmEnc::opCatch);
                body.u32(0);
                body.u8(WasmEnc::opI32Const);
                body.s32(1);
                body.u8(WasmEnc::opI32Add);
                body.u8(WasmEnc::opCatchAll);
                body.u8(WasmEnc::opLocalGet);
                body.u32(0);
                body.u8(WasmEnc::opI32Eqz);
                body.u8(WasmEnc::opIf);
                body.u8(WasmEnc::typeVoid);
                body.u8(WasmEnc::opRethrow);
                body.u32(1);
                body.u8(WasmEnc::opEnd);
                body.u8(WasmEnc::opI32Const);
                body.s32(2);
                body.u8(WasmEnc::opEnd);
                body.u8(WasmEnc::opLocalSet);
                body.u32(0);
            }
        }

        body.u8(WasmEnc::opLocalGet);
        body.u32(0);

        // Manually encode locals because local 2 is (ref null 0) and local 3 is (ref null 2).
        Builder fn;
        fn.u32(4); // 4 local declaration groups
        fn.u32(1);
        fn.u8(WasmEnc::typeAnyRef);
        fn.u32(1);
        fn.u8(WasmEnc::typeRefNull);
        fn.s32(0);
        fn.u32(1);
        fn.u8(WasmEnc::typeRefNull);
        fn.s32(2);
        fn.u32(1);
        fn.u8(WasmEnc::typeI31Ref);
        fn.bytes(body.take());
        fn.u8(WasmEnc::opEnd);
        Bytes encoded = fn.take();
        code.u32(static_cast<uint32_t>(encoded.size()));
        code.bytes(encoded);
    }
    mod.section(WasmEnc::sectionCode, code.take());

    return mod.take();
}

static std::vector<Bytes> generateGCAndEHFunction()
{
    return {
        generateGCAndEHModule(707, true),
        generateGCAndEHModule(708, false),
    };
}

// 8. CustomSections: 4,000-function module with large "name", "metadata.code.branch_hint",
// "sourceMappingURL", and unknown custom sections.
static std::vector<Bytes> generateCustomSections()
{
    PRNG rng(808);
    Builder mod;
    mod.header();

    static constexpr uint32_t funcCount = 4000;

    Builder types;
    types.u32(1);
    types.funcType({ WasmEnc::typeI32 }, { WasmEnc::typeI32 });
    mod.section(WasmEnc::sectionType, types.take());

    Builder funcs;
    funcs.u32(funcCount);
    for (uint32_t i = 0; i < funcCount; ++i)
        funcs.u32(0);
    mod.section(WasmEnc::sectionFunction, funcs.take());

    Builder exps;
    exps.u32(1);
    exps.str("entry");
    exps.u8(WasmEnc::extFunc);
    exps.u32(0);
    mod.section(WasmEnc::sectionExport, exps.take());

    // Branch hints custom section (must be valid; offsets are sorted).
    Builder branchHints;
    static constexpr uint32_t hintedFuncs = 2000;
    branchHints.u32(hintedFuncs);
    for (uint32_t f = 0; f < hintedFuncs; ++f) {
        branchHints.u32(f * 2);
        branchHints.u32(4); // 4 hints per function
        for (uint32_t h = 0; h < 4; ++h) {
            branchHints.u32(4 + h * 6); // strictly increasing offsets
            branchHints.u32(1); // payload size must be 1
            branchHints.u8(static_cast<uint8_t>(rng.below(2)));
        }
    }
    mod.customSection("metadata.code.branch_hint", branchHints.take());

    // Code section: 4,000 small functions with 4 locals each.
    Builder code;
    code.u32(funcCount);
    for (uint32_t i = 0; i < funcCount; ++i) {
        Builder body;
        body.u8(WasmEnc::opLocalGet);
        body.u32(0);
        body.u8(WasmEnc::opI32Const);
        body.s32(static_cast<int32_t>(i & 0xff));
        body.u8(WasmEnc::opI32Add);
        code.funcBody({ { 3, WasmEnc::typeI32 } }, body.take());
    }
    mod.section(WasmEnc::sectionCode, code.take());

    // "name" custom section: module name (0), 4,000 function names (1), 1,000 * 4 local names (2).
    Builder nameSection;
    // Subsection 0: module name.
    {
        Builder sub;
        sub.str("wasm_parser_bench_module");
        Bytes subBytes = sub.take();
        nameSection.u8(0);
        nameSection.u32(static_cast<uint32_t>(subBytes.size()));
        nameSection.bytes(subBytes);
    }
    // Subsection 1: function names.
    {
        Builder sub;
        sub.u32(funcCount);
        for (uint32_t i = 0; i < funcCount; ++i) {
            sub.u32(i);
            sub.str("bench_function_symbol_" + std::to_string(i));
        }
        Bytes subBytes = sub.take();
        nameSection.u8(1);
        nameSection.u32(static_cast<uint32_t>(subBytes.size()));
        nameSection.bytes(subBytes);
    }
    // Subsection 2: local names.
    {
        Builder sub;
        static constexpr uint32_t localNamedFuncs = 1000;
        sub.u32(localNamedFuncs);
        for (uint32_t i = 0; i < localNamedFuncs; ++i) {
            sub.u32(i);
            sub.u32(4);
            for (uint32_t l = 0; l < 4; ++l) {
                sub.u32(l);
                sub.str("local_var_" + std::to_string(l));
            }
        }
        Bytes subBytes = sub.take();
        nameSection.u8(2);
        nameSection.u32(static_cast<uint32_t>(subBytes.size()));
        nameSection.bytes(subBytes);
    }
    mod.customSection("name", nameSection.take());

    // "sourceMappingURL" custom section.
    {
        Builder sm;
        sm.str("https://example.invalid/wasm/bench_module.wasm.map");
        mod.customSection("sourceMappingURL", sm.take());
    }

    // Two unknown custom sections.
    {
        Bytes producers(16 * 1024);
        for (size_t i = 0; i < producers.size(); ++i)
            producers[i] = static_cast<uint8_t>((rng.next() >> 8) & 0xffu);
        mod.customSection("producers", producers);
    }
    {
        Bytes extra(32 * 1024);
        for (size_t i = 0; i < extra.size(); ++i)
            extra[i] = static_cast<uint8_t>((rng.next() >> 8) & 0xffu);
        mod.customSection("custom.bench.data", extra);
    }

    return { mod.take() };
}

// 9. StreamingChunked: ~512 KB valid module delivered in irregular chunks (1, 3, 7, 13, 64, 513 bytes).
static Bytes generateStreamingChunkedModule()
{
    return generateLargeFunctionScalar().front();
}

// 10. MalformedErrors: 1,000 deterministic invalid modules spanning 12 error categories.
static std::vector<Bytes> generateMalformedErrors()
{
    PRNG rng(1010);
    static constexpr size_t caseCount = 1000;
    std::vector<Bytes> modules;
    modules.reserve(caseCount);

    for (size_t i = 0; i < caseCount; ++i) {
        uint32_t kind = static_cast<uint32_t>(i % 12);
        Builder mod;
        switch (kind) {
        case 0: {
            // Bad magic bytes.
            mod.u8(0x00);
            mod.u8(0x61);
            mod.u8(0x73);
            mod.u8(static_cast<uint8_t>(0x6e + (i % 10)));
            mod.u8(0x01);
            mod.u8(0x00);
            mod.u8(0x00);
            mod.u8(0x00);
            break;
        }
        case 1: {
            // Bad version number.
            mod.u8(0x00);
            mod.u8(0x61);
            mod.u8(0x73);
            mod.u8(0x6d);
            mod.u8(static_cast<uint8_t>(2 + (i % 50)));
            mod.u8(0x00);
            mod.u8(0x00);
            mod.u8(0x00);
            break;
        }
        case 2: {
            // Out-of-order sections (Export before Type).
            mod.header();
            Builder exps;
            exps.u32(0);
            mod.section(WasmEnc::sectionExport, exps.take());
            Builder types;
            types.u32(1);
            types.funcType({ }, { });
            mod.section(WasmEnc::sectionType, types.take());
            break;
        }
        case 3: {
            // Truncated LEB128 in section length.
            mod.header();
            mod.u8(WasmEnc::sectionType);
            mod.u8(0x80 | static_cast<uint8_t>(i & 0x7f));
            mod.u8(0x80 | static_cast<uint8_t>((i >> 3) & 0x7f));
            break;
        }
        case 4: {
            // Overlong LEB128 (>5 bytes for varuint32 section length).
            mod.header();
            mod.u8(WasmEnc::sectionType);
            mod.u8(0x81);
            mod.u8(0x80);
            mod.u8(0x80);
            mod.u8(0x80);
            mod.u8(0x80);
            mod.u8(0x00);
            break;
        }
        case 5: {
            // Invalid UTF-8 in export name.
            mod.header();
            Builder types;
            types.u32(1);
            types.funcType({ }, { });
            mod.section(WasmEnc::sectionType, types.take());
            Builder funcs;
            funcs.u32(1);
            funcs.u32(0);
            mod.section(WasmEnc::sectionFunction, funcs.take());
            Builder exps;
            exps.u32(1);
            exps.u32(3);
            if (i & 1) {
                // Overlong UTF-8 encoding of '/'.
                exps.u8(0xc0);
                exps.u8(0xaf);
                exps.u8('a');
            } else {
                // UTF-16 surrogate U+D800 encoded in UTF-8.
                exps.u8(0xed);
                exps.u8(0xa0);
                exps.u8(0x80);
            }
            exps.u8(WasmEnc::extFunc);
            exps.u32(0);
            mod.section(WasmEnc::sectionExport, exps.take());
            break;
        }
        case 6: {
            // Type mismatch in function body (i64 returned from () -> i32).
            mod.header();
            Builder types;
            types.u32(1);
            types.funcType({ }, { WasmEnc::typeI32 });
            mod.section(WasmEnc::sectionType, types.take());
            Builder funcs;
            funcs.u32(1);
            funcs.u32(0);
            mod.section(WasmEnc::sectionFunction, funcs.take());
            Builder body;
            body.u8(WasmEnc::opI64Const);
            body.s64(static_cast<int64_t>(rng.next()));
            Builder code;
            code.u32(1);
            code.funcBody({ }, body.take());
            mod.section(WasmEnc::sectionCode, code.take());
            break;
        }
        case 7: {
            // Stack underflow (i32.add with only one operand).
            mod.header();
            Builder types;
            types.u32(1);
            types.funcType({ }, { WasmEnc::typeI32 });
            mod.section(WasmEnc::sectionType, types.take());
            Builder funcs;
            funcs.u32(1);
            funcs.u32(0);
            mod.section(WasmEnc::sectionFunction, funcs.take());
            Builder body;
            body.u8(WasmEnc::opI32Const);
            body.s32(static_cast<int32_t>(i));
            body.u8(WasmEnc::opI32Add);
            Builder code;
            code.u32(1);
            code.funcBody({ }, body.take());
            mod.section(WasmEnc::sectionCode, code.take());
            break;
        }
        case 8: {
            // Uninitialized non-defaultable local ((ref 0) read before local.set).
            mod.header();
            Builder types;
            types.u32(2);
            types.u8(WasmEnc::typeStruct);
            types.u32(0);
            types.funcType({ }, { });
            mod.section(WasmEnc::sectionType, types.take());
            Builder funcs;
            funcs.u32(1);
            funcs.u32(1);
            mod.section(WasmEnc::sectionFunction, funcs.take());
            Builder fn;
            fn.u32(1);
            fn.u32(1);
            fn.u8(WasmEnc::typeRef);
            fn.s32(0);
            fn.u8(WasmEnc::opLocalGet);
            fn.u32(0);
            fn.u8(WasmEnc::opDrop);
            fn.u8(WasmEnc::opEnd);
            Bytes encoded = fn.take();
            Builder code;
            code.u32(1);
            code.u32(static_cast<uint32_t>(encoded.size()));
            code.bytes(encoded);
            mod.section(WasmEnc::sectionCode, code.take());
            break;
        }
        case 9: {
            // Invalid branch target (br 5 at depth 0).
            mod.header();
            Builder types;
            types.u32(1);
            types.funcType({ }, { });
            mod.section(WasmEnc::sectionType, types.take());
            Builder funcs;
            funcs.u32(1);
            funcs.u32(0);
            mod.section(WasmEnc::sectionFunction, funcs.take());
            Builder body;
            body.u8(WasmEnc::opBr);
            body.u32(2 + (i % 10));
            Builder code;
            code.u32(1);
            code.funcBody({ }, body.take());
            mod.section(WasmEnc::sectionCode, code.take());
            break;
        }
        case 10: {
            // Invalid subtype (sub referencing out-of-range supertype index).
            mod.header();
            Builder types;
            types.u32(1);
            types.u8(WasmEnc::typeSub);
            types.u32(1);
            types.u32(5 + static_cast<uint32_t>(i % 20));
            types.u8(WasmEnc::typeStruct);
            types.u32(0);
            mod.section(WasmEnc::sectionType, types.take());
            break;
        }
        case 11:
        default: {
            // Trailing bytes after end in function body.
            mod.header();
            Builder types;
            types.u32(1);
            types.funcType({ }, { });
            mod.section(WasmEnc::sectionType, types.take());
            Builder funcs;
            funcs.u32(1);
            funcs.u32(0);
            mod.section(WasmEnc::sectionFunction, funcs.take());
            Builder fn;
            fn.u32(0);
            fn.u8(WasmEnc::opNop);
            fn.u8(WasmEnc::opEnd);
            fn.u8(WasmEnc::opNop); // trailing byte
            Bytes encoded = fn.take();
            Builder code;
            code.u32(1);
            code.u32(static_cast<uint32_t>(encoded.size()));
            code.bytes(encoded);
            mod.section(WasmEnc::sectionCode, code.take());
            break;
        }
        }
        modules.push_back(mod.take());
    }
    return modules;
}
// END GENERATORS

struct Checksum {
    uint64_t value { 14695981039346656037ull };

    void add(uint64_t x)
    {
        value ^= x;
        value *= 1099511628211ull;
    }

    void add(const std::string& text)
    {
        add(text.size());
        for (char c : text)
            add(static_cast<uint8_t>(c));
    }
};

static bool runsBenchmarks()
{
    auto* value = std::getenv("WEBKIT_RUN_BENCHMARKS");
    return value && *value && WTF::StringView::fromLatin1(value) != "0"_s;
}

class WasmJSRunner {
public:
    explicit WasmJSRunner(bool exposeDollarVM = false)
        : m_context(JSGlobalContextCreate(nullptr))
    {
        if (exposeDollarVM) {
            auto* globalObject = toJS(m_context);
            JSC::JSLockHolder locker(globalObject->vm());
            globalObject->exposeDollarVM(globalObject->vm());
        }

        auto* globalObj = JSContextGetGlobalObject(m_context);
        auto wasmName = adopt(JSStringCreateWithUTF8CString("WebAssembly"));
        JSValueRef exception = nullptr;
        auto* wasmVal = JSObjectGetProperty(m_context, globalObj, wasmName.get(), &exception);
        EXPECT_FALSE(exception);
        m_webAssembly = JSValueToObject(m_context, wasmVal, &exception);
        EXPECT_FALSE(exception);

        auto validateName = adopt(JSStringCreateWithUTF8CString("validate"));
        m_validateFn = JSValueToObject(m_context, JSObjectGetProperty(m_context, m_webAssembly, validateName.get(), &exception), &exception);
        EXPECT_FALSE(exception);

        auto moduleName = adopt(JSStringCreateWithUTF8CString("Module"));
        m_moduleCtor = JSValueToObject(m_context, JSObjectGetProperty(m_context, m_webAssembly, moduleName.get(), &exception), &exception);
        EXPECT_FALSE(exception);

        auto importsName = adopt(JSStringCreateWithUTF8CString("imports"));
        m_importsFn = JSValueToObject(m_context, JSObjectGetProperty(m_context, m_moduleCtor, importsName.get(), &exception), &exception);
        EXPECT_FALSE(exception);

        auto exportsName = adopt(JSStringCreateWithUTF8CString("exports"));
        m_exportsFn = JSValueToObject(m_context, JSObjectGetProperty(m_context, m_moduleCtor, exportsName.get(), &exception), &exception);
        EXPECT_FALSE(exception);

        auto customSectionsName = adopt(JSStringCreateWithUTF8CString("customSections"));
        m_customSectionsFn = JSValueToObject(m_context, JSObjectGetProperty(m_context, m_moduleCtor, customSectionsName.get(), &exception), &exception);
        EXPECT_FALSE(exception);
    }

    ~WasmJSRunner()
    {
        for (auto* array : m_protectedObjects)
            JSValueUnprotect(m_context, array);
        JSGlobalContextRelease(m_context);
    }

    JSObjectRef makeUint8ArrayView(std::span<const uint8_t> data)
    {
        JSValueRef exception = nullptr;
        auto* array = JSObjectMakeTypedArrayWithBytesNoCopy(
            m_context,
            kJSTypedArrayTypeUint8Array,
            const_cast<uint8_t*>(data.data()),
            data.size(),
            nullptr,
            nullptr,
            &exception);
        EXPECT_FALSE(exception);
        JSValueProtect(m_context, array);
        m_protectedObjects.push_back(array);
        return array;
    }

    bool validate(JSObjectRef bytesArray)
    {
        JSValueRef args[1] = { bytesArray };
        JSValueRef exception = nullptr;
        auto* result = JSObjectCallAsFunction(m_context, m_validateFn, m_webAssembly, 1, args, &exception);
        EXPECT_FALSE(exception) << describe(exception);
        return JSValueToBoolean(m_context, result);
    }

    void checkModule(JSObjectRef bytesArray, bool expectsValid, Checksum& checksum)
    {
        JSValueRef args[1] = { bytesArray };
        JSValueRef exception = nullptr;
        auto* moduleObj = JSObjectCallAsConstructor(m_context, m_moduleCtor, 1, args, &exception);
        bool valid = !exception && moduleObj;
        checksum.add(valid ? 1ull : 0ull);

        if (expectsValid) {
            EXPECT_TRUE(valid) << "unexpected Wasm error: " << describe(exception);
            if (valid)
                hashModuleMetadata(moduleObj, checksum);
        } else {
            EXPECT_FALSE(valid) << "expected invalid Wasm module to fail";
            if (exception)
                checksum.add(errorMessage(exception));
        }
    }

    JSObjectRef evaluateFunction(const char* source)
    {
        auto script = adopt(JSStringCreateWithUTF8CString(source));
        JSValueRef exception = nullptr;
        auto* val = JSEvaluateScript(m_context, script.get(), nullptr, nullptr, 1, &exception);
        EXPECT_FALSE(exception) << describe(exception);
        auto* fn = JSValueToObject(m_context, val, &exception);
        EXPECT_FALSE(exception);
        JSValueProtect(m_context, fn);
        m_protectedObjects.push_back(fn);
        return fn;
    }

    JSObjectRef makeJSArray(const std::vector<JSObjectRef>& items)
    {
        std::vector<JSValueRef> vals(items.begin(), items.end());
        JSValueRef exception = nullptr;
        auto* arr = JSObjectMakeArray(m_context, vals.size(), vals.data(), &exception);
        EXPECT_FALSE(exception);
        JSValueProtect(m_context, arr);
        m_protectedObjects.push_back(arr);
        return arr;
    }

    double callNumberFunction(JSObjectRef fn, JSObjectRef arg)
    {
        JSValueRef args[1] = { arg };
        JSValueRef exception = nullptr;
        auto* res = JSObjectCallAsFunction(m_context, fn, nullptr, 1, args, &exception);
        EXPECT_FALSE(exception) << describe(exception);
        return JSValueToNumber(m_context, res, &exception);
    }

private:
    std::string describe(JSValueRef value)
    {
        if (!value)
            return { };
        auto string = adopt(JSValueToStringCopy(m_context, value, nullptr));
        if (!string)
            return { };
        std::string result(JSStringGetMaximumUTF8CStringSize(string.get()), '\0');
        size_t written = JSStringGetUTF8CString(string.get(), result.data(), result.size());
        result.resize(written ? written - 1 : 0);
        return result;
    }

    std::string errorMessage(JSValueRef exception)
    {
        auto* obj = JSValueToObject(m_context, exception, nullptr);
        if (!obj)
            return describe(exception);
        auto msgName = adopt(JSStringCreateWithUTF8CString("message"));
        auto* msgVal = JSObjectGetProperty(m_context, obj, msgName.get(), nullptr);
        return msgVal ? describe(msgVal) : describe(exception);
    }

    uint64_t arrayLength(JSValueRef value)
    {
        auto* obj = JSValueToObject(m_context, value, nullptr);
        if (!obj)
            return 0;
        auto lenName = adopt(JSStringCreateWithUTF8CString("length"));
        auto* lenVal = JSObjectGetProperty(m_context, obj, lenName.get(), nullptr);
        return lenVal ? static_cast<uint64_t>(JSValueToNumber(m_context, lenVal, nullptr)) : 0;
    }

    void hashModuleMetadata(JSObjectRef moduleObj, Checksum& checksum)
    {
        JSValueRef args[1] = { moduleObj };
        JSValueRef exception = nullptr;
        auto* importsArr = JSObjectCallAsFunction(m_context, m_importsFn, m_moduleCtor, 1, args, &exception);
        EXPECT_FALSE(exception);
        checksum.add(arrayLength(importsArr));

        auto* exportsArr = JSObjectCallAsFunction(m_context, m_exportsFn, m_moduleCtor, 1, args, &exception);
        EXPECT_FALSE(exception);
        checksum.add(arrayLength(exportsArr));

        static const char* const customNames[4] = { "name", "metadata.code.branch_hint", "sourceMappingURL", "producers" };
        for (const char* name : customNames) {
            auto nameStr = adopt(JSStringCreateWithUTF8CString(name));
            JSValueRef customArgs[2] = { moduleObj, JSValueMakeString(m_context, nameStr.get()) };
            auto* customArr = JSObjectCallAsFunction(m_context, m_customSectionsFn, m_moduleCtor, 2, customArgs, &exception);
            EXPECT_FALSE(exception);
            checksum.add(arrayLength(customArr));
        }
    }

    JSGlobalContextRef m_context { nullptr };
    JSObjectRef m_webAssembly { nullptr };
    JSObjectRef m_validateFn { nullptr };
    JSObjectRef m_moduleCtor { nullptr };
    JSObjectRef m_importsFn { nullptr };
    JSObjectRef m_exportsFn { nullptr };
    JSObjectRef m_customSectionsFn { nullptr };
    std::vector<JSObjectRef> m_protectedObjects;
};

// Reference checksums captured on the baseline C++ build and fixed pass counts
// targeting ~1.25 s per shape on Release builds.
static constexpr uint64_t checksumLEB128Heavy = 0xbee781b4e203022full;
static constexpr unsigned passesLEB128Heavy = 500;
static constexpr uint64_t checksumSmallModules = 0x570d7fe51c007fe5ull;
static constexpr unsigned passesSmallModules = 5;
static constexpr uint64_t checksumLargeModuleSections = 0x8d10278318d044ccull;
static constexpr unsigned passesLargeModuleSections = 1300;
static constexpr uint64_t checksumComplexGCTypes = 0xbee781b4e203022full;
static constexpr unsigned passesComplexGCTypes = 500;
static constexpr uint64_t checksumLargeFunctionScalar = 0xbee781b4e203022full;
static constexpr unsigned passesLargeFunctionScalar = 250;
static constexpr uint64_t checksumSIMDAndAtomics = 0xbee781b4e203022full;
static constexpr unsigned passesSIMDAndAtomics = 560;
static constexpr uint64_t checksumGCAndEHFunction = 0xc921bd45a79603bdull;
static constexpr unsigned passesGCAndEHFunction = 220;
static constexpr uint64_t checksumCustomSections = 0x2792ebac90b262d3ull;
static constexpr unsigned passesCustomSections = 540;
static constexpr uint64_t checksumStreamingChunked = 0x64c1ecc50956ebe8ull;
static constexpr unsigned passesStreamingChunked = 5000;
static constexpr uint64_t checksumMalformedErrors = 0x3ca2cd92a4b63dbaull;
static constexpr unsigned passesMalformedErrors = 13;

static void initializeJSCForWasmBench()
{
    JSC::initialize([] {
        JSC::Config::enableRestrictedOptions();
        JSC::Options::useDollarVM() = true;
    });
}

static void runValidateBenchmark(WTF::ASCIILiteral name, std::vector<Bytes>&& modules, bool expectsValid, uint64_t expectedChecksum, unsigned passes)
{
    initializeJSCForWasmBench();
    WasmJSRunner runner;

    size_t totalBytes = 0;
    std::vector<JSObjectRef> views;
    views.reserve(modules.size());
    for (const auto& mod : modules) {
        totalBytes += mod.size();
        views.push_back(runner.makeUint8ArrayView(std::span<const uint8_t>(mod)));
    }

    Checksum checksum;
    for (auto* view : views)
        runner.checkModule(view, expectsValid, checksum);

    EXPECT_EQ(checksum.value, expectedChecksum) << name << " checksum=0x" << std::hex << std::setfill('0') << std::setw(16) << checksum.value << "ull";

    if (!runsBenchmarks())
        return;

    auto start = WTF::MonotonicTime::now();
    for (unsigned pass = 0; pass < passes; ++pass) {
        for (auto* view : views)
            runner.validate(view);
    }
    double seconds = (WTF::MonotonicTime::now() - start).seconds();

    double bytes = static_cast<double>(totalBytes) * passes;
    SAFE_PRINTF("%s: %.1f ms %.1f MB/s checksum=%016llx\n", name, seconds * 1000, bytes / seconds / 1e6, static_cast<unsigned long long>(checksum.value));
    std::fflush(stdout);
}

static void runStreamingBenchmark(WTF::ASCIILiteral name, Bytes&& moduleBytes, uint64_t expectedChecksum, unsigned passes)
{
    initializeJSCForWasmBench();
    WasmJSRunner runner(true);

    auto moduleSpan = std::span<const uint8_t>(moduleBytes);
    auto* fullView = runner.makeUint8ArrayView(moduleSpan);

    // Slice into repeating irregular chunk sizes straddling header, section, varint, and function boundaries.
    static constexpr size_t chunkPattern[6] = { 1, 3, 7, 13, 64, 513 };
    std::vector<JSObjectRef> chunkViews;
    size_t offset = 0;
    size_t patternIndex = 0;
    while (offset < moduleSpan.size()) {
        size_t chunkSize = chunkPattern[patternIndex % 6];
        ++patternIndex;
        if (chunkSize > moduleSpan.size() - offset)
            chunkSize = moduleSpan.size() - offset;
        chunkViews.push_back(runner.makeUint8ArrayView(moduleSpan.subspan(offset, chunkSize)));
        offset += chunkSize;
    }
    auto* chunksJSArray = runner.makeJSArray(chunkViews);

    auto* streamOnceFn = runner.evaluateFunction(
        "(function(chunks) {"
        "  const parser = $vm.createWasmStreamingParser();"
        "  let h = 2166136261 | 0;"
        "  for (let i = 0; i < chunks.length; ++i) {"
        "    const state = parser.addBytes(chunks[i]);"
        "    h = Math.imul(h ^ state, 16777619);"
        "  }"
        "  const finalState = parser.finalize();"
        "  h = Math.imul(h ^ finalState, 16777619);"
        "  return (h >>> 0) * 16 + finalState;"
        "})");

    auto* streamFastFn = runner.evaluateFunction(
        "(function(chunks) {"
        "  const parser = $vm.createWasmStreamingParser();"
        "  for (let i = 0; i < chunks.length; ++i)"
        "    parser.addBytes(chunks[i]);"
        "  return parser.finalize();"
        "})");

    Checksum checksum;
    runner.checkModule(fullView, true, checksum);
    uint64_t streamResult = static_cast<uint64_t>(runner.callNumberFunction(streamOnceFn, chunksJSArray));
    uint64_t finalState = streamResult & 0xfu;
    EXPECT_EQ(finalState, 7ull); // StreamingParser::State::Finished
    checksum.add(streamResult);

    EXPECT_EQ(checksum.value, expectedChecksum) << name << " checksum=0x" << std::hex << std::setfill('0') << std::setw(16) << checksum.value << "ull";

    if (!runsBenchmarks())
        return;

    auto start = WTF::MonotonicTime::now();
    for (unsigned pass = 0; pass < passes; ++pass)
        runner.callNumberFunction(streamFastFn, chunksJSArray);
    double seconds = (WTF::MonotonicTime::now() - start).seconds();

    double bytes = static_cast<double>(moduleBytes.size()) * passes;
    SAFE_PRINTF("%s: %.1f ms %.1f MB/s checksum=%016llx\n", name, seconds * 1000, bytes / seconds / 1e6, static_cast<unsigned long long>(checksum.value));
    std::fflush(stdout);
}

} // namespace

// Every test is one shape, so that each runs in a process of its own.
TEST(WasmParserBench, StartUp) { }

TEST(WasmParserBench, LEB128Heavy) { runValidateBenchmark("LEB128Heavy"_s, generateLEB128Heavy(), true, checksumLEB128Heavy, passesLEB128Heavy); }
TEST(WasmParserBench, SmallModules) { runValidateBenchmark("SmallModules"_s, generateSmallModules(), true, checksumSmallModules, passesSmallModules); }
TEST(WasmParserBench, LargeModuleSections) { runValidateBenchmark("LargeModuleSections"_s, generateLargeModuleSections(), true, checksumLargeModuleSections, passesLargeModuleSections); }
TEST(WasmParserBench, ComplexGCTypes) { runValidateBenchmark("ComplexGCTypes"_s, generateComplexGCTypes(), true, checksumComplexGCTypes, passesComplexGCTypes); }
TEST(WasmParserBench, LargeFunctionScalar) { runValidateBenchmark("LargeFunctionScalar"_s, generateLargeFunctionScalar(), true, checksumLargeFunctionScalar, passesLargeFunctionScalar); }
TEST(WasmParserBench, SIMDAndAtomics) { runValidateBenchmark("SIMDAndAtomics"_s, generateSIMDAndAtomics(), true, checksumSIMDAndAtomics, passesSIMDAndAtomics); }
TEST(WasmParserBench, GCAndEHFunction) { runValidateBenchmark("GCAndEHFunction"_s, generateGCAndEHFunction(), true, checksumGCAndEHFunction, passesGCAndEHFunction); }
TEST(WasmParserBench, CustomSections) { runValidateBenchmark("CustomSections"_s, generateCustomSections(), true, checksumCustomSections, passesCustomSections); }
TEST(WasmParserBench, StreamingChunked) { runStreamingBenchmark("StreamingChunked"_s, generateStreamingChunkedModule(), checksumStreamingChunked, passesStreamingChunked); }
TEST(WasmParserBench, MalformedErrors) { runValidateBenchmark("MalformedErrors"_s, generateMalformedErrors(), false, checksumMalformedErrors, passesMalformedErrors); }

} // namespace TestWebKitAPI
