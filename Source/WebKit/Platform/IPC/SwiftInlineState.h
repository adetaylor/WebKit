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

#include <cstddef>
#include <new>
#include <span>
#include <type_traits>
#include <utility>
#include <wtf/Assertions.h>
#include <wtf/StdLibExtras.h>
#include <wtf/SwiftBridging.h>

// Declared by the generated header's <swiftToCxx/_SwiftCxxInteroperability.h>, which a file that calls set() includes.
namespace swift::_impl {
class RefCountedClass;
class _impl_RefCountedClass;
}

namespace IPC {

class SwiftInlineState;

// What a holder's swiftInlineStateObject() returns: the object a SwiftInlineState holds, unretained, or null. Only a
// SwiftInlineState makes one (its private constructor), so Swift can make no token that is not null: it has no
// initializer but the importer's zero init(), and C++ no route but a copy of one a slot handed out. The type is
// SWIFT_UNSAFE, so a Swift expression of it needs `unsafe` too, and its one reader is unsafe; SwiftInlineState.swift
// alone uses it.
class SWIFT_UNSAFE SwiftInlineStateObject {
public:
    SWIFT_UNSAFE void* _Nullable pointer() const { return m_pointer; }

private:
    friend class SwiftInlineState;
    explicit SwiftInlineStateObject(void* _Nullable pointer)
        : m_pointer(pointer)
    {
    }

    void* _Nullable m_pointer SWIFT_UNAVAILABLE_IN_SWIFT;
};

// The Swift state of a C++ class: one Swift class exposed to C++ (@_expose(Cxx)), set once in the holder's constructor and
// held at +1 until the holder's destructor. C++ reads it with get<State>(); Swift reads it through the holder's
// swiftInlineStateObject() and the SwiftInlineStateHolder layer (SwiftInlineState.swift), never directly. That layer is the
// platform safety layer (UNSAFETY.md, "P"), and its unsafe parts are what rdar://192229219 replaces.
// FIXME: (rdar://192229219) Hold the Swift state as its Swift class once a C++ class Swift imports can hold a Swift object and Swift can read it back.
class SwiftInlineState {
public:
    SwiftInlineState() = default;
    SwiftInlineState(const SwiftInlineState&) = delete;
    SwiftInlineState(SwiftInlineState&&) = delete;
    SwiftInlineState& operator=(const SwiftInlineState&) = delete;
    SwiftInlineState& operator=(SwiftInlineState&&) = delete;

    ~SwiftInlineState()
    {
        // Cleared before the release, so a read from the state's deinit or from a later member's destructor traps.
        auto destroy = std::exchange(m_destroy, nullptr);
        m_object = nullptr;
        if (destroy)
            destroy(*this);
    }

    // State is the C++ class the generated header gives an exposed Swift class: one pointer, the object at +1.
    template<typename State> SWIFT_UNSAFE void set(State state)
    {
        static_assert(std::is_base_of_v<swift::_impl::RefCountedClass, State>, "the state is a Swift class exposed to C++");
        static_assert(sizeof(State) == sizeof(void*) && alignof(State) <= alignof(void*));
        RELEASE_ASSERT(!m_destroy);
        auto& stored = *new (m_storage) State(WTF::move(state));
        m_destroy = [](SwiftInlineState& holder) {
            holder.storedState<State>().~State();
        };
        m_object = opaquePointer(stored);
    }

    template<typename State> SWIFT_UNSAFE State& get()
    {
        RELEASE_ASSERT(m_destroy);
        return storedState<State>();
    }

    // The Swift object, unretained: null before set() and once the destructor has begun. For a holder's
    // swiftInlineStateObject() only (SWIFT_INLINE_STATE_ACCESSOR), which SwiftInlineState.swift alone calls.
    SWIFT_UNSAFE SwiftInlineStateObject object() const { return SwiftInlineStateObject { m_object }; }

private:
    template<typename State> State& storedState()
    {
        return *std::launder(spanReinterpretCast<State>(std::span { m_storage }).data());
    }

    // Access is a parameter only so that the name is looked up where set() is instantiated, after the generated header.
    template<typename State, typename Access = swift::_impl::_impl_RefCountedClass> static void* _Nonnull opaquePointer(const State& state)
    {
        return Access::getOpaquePointer(state);
    }

    alignas(void*) std::byte m_storage[sizeof(void*)] SWIFT_UNAVAILABLE_IN_SWIFT { };
    void (*m_destroy)(SwiftInlineState&) SWIFT_UNAVAILABLE_IN_SWIFT { nullptr };
    void* _Nullable m_object SWIFT_UNAVAILABLE_IN_SWIFT { nullptr };
};

} // namespace IPC

// What a holder declares, once, for the Swift layer: the accessor SwiftInlineStateHolder requires. The member must be an
// IPC::SwiftInlineState data member of the holder itself, not in a union; the body is a complete-class context, so it
// may be declared after the macro. The holder must be a shared reference that Swift retains (SWIFT_SHARED_REFERENCE)
// and whose ref and deref Swift sees only as unsafe, since the Swift layer relies on the caller's reference keeping the
// holder alive. A holder declares its accessor only with this macro.
#define SWIFT_INLINE_STATE_ACCESSOR(member) \
    SWIFT_UNSAFE IPC::SwiftInlineStateObject swiftInlineStateObject() const \
    { \
        using SwiftInlineStateHolderType = std::remove_cvref_t<decltype(*this)>; \
        static_assert(std::is_same_v<decltype(&SwiftInlineStateHolderType::member), IPC::SwiftInlineState SwiftInlineStateHolderType::*>, \
            "SWIFT_INLINE_STATE_ACCESSOR names an IPC::SwiftInlineState data member of the holder itself"); \
        return member.object(); \
    }
