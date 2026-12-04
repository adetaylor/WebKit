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

#include "Decoder.h"
#include <memory>
#include <wtf/Assertions.h>
#include <wtf/StdLibExtras.h>
#include <wtf/SwiftBridging.h>

namespace IPC {

// Owns a received Decoder. Move-only; SWIFT_SELF_CONTAINED lets Swift hold it without a lifetime annotation.
// FIXME: (rdar://192678485) Hold the decoder's std::unique_ptr in Swift once Swift imports a uniquely owned C++ object.
class SWIFT_SELF_CONTAINED ReceivedDecoder {
public:
    ReceivedDecoder() = default;
    explicit ReceivedDecoder(std::unique_ptr<Decoder>&& decoder)
        : m_decoder(WTF::move(decoder))
    {
    }

    ReceivedDecoder(const ReceivedDecoder&) = delete;
    ReceivedDecoder& operator=(const ReceivedDecoder&) = delete;
    ReceivedDecoder(ReceivedDecoder&&) = default;
    ReceivedDecoder& operator=(ReceivedDecoder&&) = default;
    ~ReceivedDecoder() = default;

    bool isNull() const { return !m_decoder; }
    Decoder& get()
    {
        RELEASE_ASSERT(m_decoder);
        return *m_decoder;
    }
    DecoderHeader header() const
    {
        RELEASE_ASSERT(m_decoder);
        return m_decoder->header();
    }
    bool isValid() const
    {
        RELEASE_ASSERT(m_decoder);
        return m_decoder->isValid();
    }
    bool isAllowedWhenWaitingForSyncReply() const
    {
        RELEASE_ASSERT(m_decoder);
        return m_decoder->isAllowedWhenWaitingForSyncReply();
    }
    SWIFT_UNSAFE std::unique_ptr<Decoder> release() { return WTF::move(m_decoder); }

    explicit operator bool() const { return !!m_decoder; }
    Decoder* operator->() { return &get(); }
    Decoder& operator*() { return get(); }

private:
    std::unique_ptr<Decoder> m_decoder;
};

} // namespace IPC
