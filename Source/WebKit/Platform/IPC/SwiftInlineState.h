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
#include <wtf/Assertions.h>
#include <wtf/StdLibExtras.h>
#include <wtf/SwiftBridging.h>

namespace IPC {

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
        if (!m_destroy)
            return;
        m_destroy(*this);
    }

    template<typename State> SWIFT_UNSAFE void set(State state)
    {
        static_assert(sizeof(State) == sizeof(void*) && alignof(State) <= alignof(void*));
        RELEASE_ASSERT(!m_destroy);
        new (m_storage) State(WTF::move(state));
        m_destroy = [](SwiftInlineState& holder) {
            holder.storedState<State>().~State();
        };
    }

    template<typename State> SWIFT_UNSAFE State& get()
    {
        RELEASE_ASSERT(m_destroy);
        return storedState<State>();
    }

private:
    template<typename State> State& storedState()
    {
        return *std::launder(spanReinterpretCast<State>(std::span { m_storage }).data());
    }

    alignas(void*) std::byte m_storage[sizeof(void*)] SWIFT_UNAVAILABLE_IN_SWIFT { };
    void (*m_destroy)(SwiftInlineState&) SWIFT_UNAVAILABLE_IN_SWIFT { nullptr };
};

} // namespace IPC
