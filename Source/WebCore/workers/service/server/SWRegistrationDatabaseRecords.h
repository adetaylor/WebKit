/*
 * Copyright (C) 2023 Apple Inc. All rights reserved.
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

#include <span>
#include <wtf/Forward.h>
#include <wtf/RefCountable.h>
#include <wtf/SwiftBridging.h>
#include <wtf/UniqueRef.h>
#include <wtf/Vector.h>
#include <wtf/text/WTFString.h>

namespace WebCore {

struct ClientOrigin;
struct ServiceWorkerContextData;

// The rows a SELECT * of Records returns, each decoded, validated and kept, or logged and skipped.
class SWRegistrationRecordSet {
public:
    SWRegistrationRecordSet();
    SWRegistrationRecordSet(SWRegistrationRecordSet&&);
    ~SWRegistrationRecordSet();

    void append(const String& keyColumn, const String& originColumn, const String& scopePathColumn, const String& topOriginColumn,
        double lastUpdateCheckTimeColumn, const String& updateViaCacheColumn, const String& scriptURLColumn, const String& workerTypeColumn,
        NOESCAPE std::span<const uint8_t> contentSecurityPolicyDataSpan, NOESCAPE std::span<const uint8_t> coepDataSpan,
        const String& referrerPolicy, NOESCAPE std::span<const uint8_t> scriptResourceMapDataSpan,
        NOESCAPE std::span<const uint8_t> certificateInfoDataSpan, NOESCAPE std::span<const uint8_t> navigationPreloadStateDataSpan,
        NOESCAPE std::span<const uint8_t> routesDataSpan);
    void markFailed() { m_failed = true; }
    SWIFT_UNAVAILABLE_IN_SWIFT std::optional<Vector<ServiceWorkerContextData>> takeResult();

private:
    struct Impl;
    UniqueRef<Impl> m_impl;
    bool m_failed { false };
} SWIFT_NONCOPYABLE;

class SWRegistrationOriginSet {
public:
    SWRegistrationOriginSet();
    SWRegistrationOriginSet(SWRegistrationOriginSet&&);
    ~SWRegistrationOriginSet();

    void append(const String& topOriginColumn, const String& originColumn);
    void markFailed() { m_failed = true; }
    SWIFT_UNAVAILABLE_IN_SWIFT std::optional<HashSet<ClientOrigin>> takeResult();

private:
    struct Impl;
    UniqueRef<Impl> m_impl;
    bool m_failed { false };
} SWIFT_NONCOPYABLE;

// One INSERT's six blobs, encoded as the Records columns store them.
class SWRegistrationRecordRow {
public:
    SWIFT_UNAVAILABLE_IN_SWIFT static SWRegistrationRecordRow encode(const ServiceWorkerContextData&);
    SWRegistrationRecordRow(SWRegistrationRecordRow&&);
    ~SWRegistrationRecordRow();

    std::span<const uint8_t> contentSecurityPolicy() const LIFETIME_BOUND { return m_contentSecurityPolicy.span(); }
    std::span<const uint8_t> crossOriginEmbedderPolicy() const LIFETIME_BOUND { return m_crossOriginEmbedderPolicy.span(); }
    std::span<const uint8_t> scriptResourceMap() const LIFETIME_BOUND { return m_scriptResourceMap.span(); }
    std::span<const uint8_t> certificateInfo() const LIFETIME_BOUND { return m_certificateInfo.span(); }
    std::span<const uint8_t> navigationPreloadState() const LIFETIME_BOUND { return m_navigationPreloadState.span(); }
    std::span<const uint8_t> routes() const LIFETIME_BOUND { return m_routes.span(); }

private:
    SWRegistrationRecordRow() = default;

    Vector<uint8_t> m_contentSecurityPolicy;
    Vector<uint8_t> m_crossOriginEmbedderPolicy;
    Vector<uint8_t> m_scriptResourceMap;
    Vector<uint8_t> m_certificateInfo;
    Vector<uint8_t> m_navigationPreloadState;
    Vector<uint8_t> m_routes;
} SWIFT_NONCOPYABLE;

// FIXME: (rdar://170854276) Swift cannot spell a class template specialization; this alias goes when it can.
using SWRegistrationRecordRowArgument = WTF::MoveOnlyArgument<SWRegistrationRecordRow>;

// FIXME: (rdar://170854276) Swift cannot spell a class template specialization; this alias goes when it can.
using SWRegistrationOptionalCount = std::optional<int32_t>;

enum class SWRegistrationPrepareResult : uint8_t { Ready, Failed, FailedKeepingConnection };

} // namespace WebCore
