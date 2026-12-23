/* Copyright (C) 2026 Apple Inc. All rights reserved.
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
#include "WasmAddressType.h"

#if ENABLE(WEBASSEMBLY)

#include "B3Type.h"
#include "BytecodeGeneratorContext.h"
#include "JSBigIntSwiftDigits.h"
#include "ParserSwiftTypes.h"
#include "TemporalSwiftBoundary.h"
#include "WasmOps.h"
#include "WasmSwiftBoundary.h"
#include "YarrErrorCode.h"
#include "YarrInterpreterSwiftTypes.h"

#include "JSCSwift-Swift.h" // NOLINT(build/include_order)

namespace JSC { namespace Wasm {

AddressType::AddressType(TypeKind typeKind)
{
    m_type = static_cast<AddressType::Kind>(JSCSwift::wasmAddressTypeFromWasmTypeKind(static_cast<int8_t>(typeKind)));
}

#if !PLATFORM(PLAYSTATION) && ENABLE(JIT)
AddressType::AddressType(B3::Type type)
{
    m_type = static_cast<AddressType::Kind>(JSCSwift::wasmAddressTypeFromB3TypeKind(static_cast<uint32_t>(type.kind())));
}
#endif

TypeKind AddressType::asWasmTypeKind() const
{
    return static_cast<TypeKind>(JSCSwift::wasmAddressTypeAsWasmTypeKind(static_cast<int8_t>(m_type)));
}

Wasm::Type AddressType::asWasmType() const
{
    return Type { asWasmTypeKind(), 0 };
}

#if !PLATFORM(PLAYSTATION) && ENABLE(JIT)
B3::TypeKind AddressType::asB3TypeKind() const
{
    return static_cast<B3::TypeKind>(JSCSwift::wasmAddressTypeAsB3TypeKind(static_cast<int8_t>(m_type)));
}
#endif

} }

#endif // ENABLE(WEBASSEMBLY)
