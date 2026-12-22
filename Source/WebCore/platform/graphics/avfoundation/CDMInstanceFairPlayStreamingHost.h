/*
 * Copyright (C) 2017-2026 Apple Inc. All rights reserved.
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

#if ENABLE(ENCRYPTED_MEDIA) && HAVE(AVCONTENTKEYSESSION)

#include <WebCore/CDMInstanceSession.h>
#include <WebCore/CDMMessageType.h>
#include <WebCore/SharedBuffer.h>
#include <span>
#include <wtf/EscapableByteSpan.h>
#include <wtf/Logger.h>
#include <wtf/RefCountable.h>
#include <wtf/RefCounted.h>
#include <wtf/SwiftBridging.h>
#include <wtf/Vector.h>
#include <wtf/WeakPtr.h>

#ifdef __OBJC__
@class AVContentKeyRequest;
#endif

namespace WebCore {

class CDMInstance;
class CDMInstanceFairPlayStreamingAVFObjC;
class CDMInstanceSessionFairPlayStreamingAVFObjC;

// What the Swift FairPlay Streaming instance and sessions (CDMInstanceFairPlayStreamingAVF.swift) reach of the C++
// CDMInstance and CDMInstanceSession that own them. Byte views are UTF-8 for text; a key status list is its key IDs
// back to back, their sizes, and one CDMKeyStatus per key ID.

using FairPlayUInt32Span = std::span<const uint32_t>;

inline constexpr uint32_t fairPlayEmptyKeyIDSizes[1] { };

// The sizes of key IDs passed to Swift back to back.
struct SWIFT_VIEW FairPlayKeyIDSizes {
    std::span<const uint32_t> sizes;
    ALWAYS_INLINE FairPlayUInt32Span span() const LIFETIME_BOUND { return sizes.empty() ? std::span { fairPlayEmptyKeyIDSizes }.first<0>() : sizes; }
};

enum class FairPlayLoadSessionStatus : uint8_t {
    NotHandled,
    Succeeded,
    MismatchedSessionType,
    NoSessionData,
};

// Refers to the C++ instance weakly: the C++ instance owns the Swift one.
class FairPlayInstanceHost final : public RefCounted<FairPlayInstanceHost> {
public:
    static Ref<FairPlayInstanceHost> create(CDMInstanceFairPlayStreamingAVFObjC&);
    ~FairPlayInstanceHost();

    void unrequestedInitializationDataReceived(WTF::SpanUInt8 initDataType NOESCAPE, WTF::SpanUInt8 initData NOESCAPE) const;
    void keyStatusesChanged() const;
    const Logger* loggerForSwift() const;
    // The check of ALWAYS_LOG, ERROR_LOG and INFO_LOG on the EME channel, which Swift makes before it builds a WTF.LogContext.
    bool willLogFromSwift(WTFLogLevel) const;
    ASCIILiteral logClassName() const;
    uint64_t logIdentifier() const;

#ifdef __swift__
    // FIXME: rdar://165684636 means we have to define these at this level of the type hierarchy.
    SWIFT_UNSAFE void ref() const { RefCounted<FairPlayInstanceHost>::ref(); }
    SWIFT_UNSAFE void deref() const { RefCounted<FairPlayInstanceHost>::deref(); }
#endif

private:
    explicit FairPlayInstanceHost(CDMInstanceFairPlayStreamingAVFObjC&);

    WeakPtr<CDMInstanceFairPlayStreamingAVFObjC> m_instance;
} DERIVED_CLASS_SWIFT_SHARED_REFERENCE(.ref, .deref);

// Refers to the C++ session weakly: the C++ session owns the Swift one.
class FairPlaySessionHost final : public RefCounted<FairPlaySessionHost> {
public:
    static Ref<FairPlaySessionHost> create(CDMInstanceSessionFairPlayStreamingAVFObjC&);
    ~FairPlaySessionHost();

    bool hasClient() const;
    void sendMessage(CDMMessageType, WTF::SpanUInt8 message NOESCAPE) const;
    void sessionIdChanged(WTF::SpanUInt8 sessionId NOESCAPE) const;
    void updateKeyStatuses(WTF::SpanUInt8 keyIDs NOESCAPE, FairPlayUInt32Span keyIDSizes NOESCAPE, WTF::SpanUInt8 statuses NOESCAPE) const;
    const Logger* loggerForSwift() const;
    // The check of ALWAYS_LOG, ERROR_LOG and INFO_LOG on the EME channel, which Swift makes before it builds a WTF.LogContext.
    bool willLogFromSwift(WTFLogLevel) const;
    ASCIILiteral logClassName() const;
    uint64_t logIdentifier() const;

#ifdef __swift__
    SWIFT_UNSAFE void ref() const { RefCounted<FairPlaySessionHost>::ref(); }
    SWIFT_UNSAFE void deref() const { RefCounted<FairPlaySessionHost>::deref(); }
#endif

private:
    explicit FairPlaySessionHost(CDMInstanceSessionFairPlayStreamingAVFObjC&);

    WeakPtr<CDMInstanceSessionFairPlayStreamingAVFObjC> m_session;
} DERIVED_CLASS_SWIFT_SHARED_REFERENCE(.ref, .deref);

// The C++ callbacks of a license request and a license update, which the Swift session calls at most once (a second
// call traps). A license's session identifier is null unless the Swift side has one. The update box takes
// LicenseUpdateCallback's optionals by value, and the C++ forwards them to its rvalue references.
using FairPlayLicenseBox = CompletionHandlerBox<void(Ref<SharedBuffer>&&, const String&, bool, CDMInstanceSession::SuccessValue)>;
using FairPlayKeyStatusVector = CDMInstanceSession::KeyStatusVector;
using FairPlayKeyStatusPair = std::pair<CDMKeyID, CDMKeyStatus>;
using FairPlayMessage = CDMInstanceSession::Message;
using FairPlayChangedKeys = std::optional<FairPlayKeyStatusVector>;
using FairPlayChangedMessage = std::optional<FairPlayMessage>;
using FairPlayUpdateBox = CompletionHandlerBox<void(bool sessionWasClosed, FairPlayChangedKeys, std::optional<double>, FairPlayChangedMessage, CDMInstanceSession::SuccessValue)>;

#ifdef __OBJC__
// -[AVContentKeyRequest makeStreamingContentKeyRequestDataForApp:contentIdentifier:options:completionHandler:], or the
// exception it throws, which Swift can't catch.
NSException * _Nullable makeFairPlayStreamingContentKeyRequestData(AVContentKeyRequest * _Nonnull, NSData * _Nullable appIdentifier, NSData * _Nullable contentIdentifier, NSDictionary * _Nullable options, void (^ _Nonnull NS_SWIFT_SENDABLE completionHandler)(NSData * _Nullable, NSError * _Nullable));
#endif

} // namespace WebCore

#endif // ENABLE(ENCRYPTED_MEDIA) && HAVE(AVCONTENTKEYSESSION)
