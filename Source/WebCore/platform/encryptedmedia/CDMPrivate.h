/*
 * Copyright (C) 2016 Apple Inc. All rights reserved.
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

#if ENABLE(ENCRYPTED_MEDIA)

#include <WebCore/CDMInstance.h>
#include <WebCore/CDMRequirement.h>
#include <WebCore/CDMSessionType.h>
#include <WebCore/CDMKeySystemConfiguration.h>
#include <wtf/CheckedPtr.h>
#include <wtf/CheckedRef.h>
#include <wtf/Forward.h>
#include <wtf/RefCounted.h>
#include <wtf/SwiftBridging.h>
#include <wtf/TZoneMalloc.h>
#include <wtf/WeakPtr.h>

IGNORE_CLANG_WARNINGS_BEGIN("nullability-completeness")

#if !RELEASE_LOG_DISABLED
namespace WTF {
class Logger;
}
#endif

namespace WebCore {

struct CDMMediaCapability;
struct CDMRestrictions;
class SharedBuffer;

enum class CDMPrivateLocalStorageAccess : bool {
    NotAllowed,
    Allowed,
};

class CDMPrivateClient {
public:
    virtual ~CDMPrivateClient() = default;

#if !RELEASE_LOG_DISABLED
    virtual const Logger& logger() const = 0;
#endif
};

class CDMPrivate : public CanMakeWeakPtr<CDMPrivate>, public CanMakeCheckedPtr<CDMPrivate> {
    WTF_MAKE_TZONE_ALLOCATED_EXPORT(CDMPrivate, WEBCORE_EXPORT);
    WTF_OVERRIDE_DELETE_FOR_CHECKED_PTR(CDMPrivate);
public:
    WEBCORE_EXPORT virtual ~CDMPrivate();

#if !RELEASE_LOG_DISABLED
    virtual void setLogIdentifier(uint64_t) { };
#endif

    using LocalStorageAccess = CDMPrivateLocalStorageAccess;

    using SupportedConfigurationCallback = Function<void(std::optional<CDMKeySystemConfiguration>)>;
    WEBCORE_EXPORT virtual void getSupportedConfiguration(CDMKeySystemConfiguration&& candidateConfiguration, LocalStorageAccess, SupportedConfigurationCallback&&);

    virtual Vector<String> supportedInitDataTypes() const = 0;
    virtual bool supportsConfiguration(const CDMKeySystemConfiguration&) const = 0;
    virtual bool supportsConfigurationWithRestrictions(const CDMKeySystemConfiguration&, const CDMRestrictions&) const = 0;
    virtual bool supportsSessionTypeWithConfiguration(const CDMSessionType&, const CDMKeySystemConfiguration&) const = 0;
    virtual Vector<String> supportedRobustnesses() const = 0;
    virtual CDMRequirement distinctiveIdentifiersRequirement(const CDMKeySystemConfiguration&, const CDMRestrictions&) const = 0;
    virtual CDMRequirement persistentStateRequirement(const CDMKeySystemConfiguration&, const CDMRestrictions&) const = 0;
    virtual bool distinctiveIdentifiersAreUniquePerOriginAndClearable(const CDMKeySystemConfiguration&) const = 0;
    virtual RefPtr<CDMInstance> createInstance() = 0;
    virtual void loadAndInitialize() = 0;
    virtual bool supportsServerCertificates() const = 0;
    virtual bool supportsSessions() const = 0;
    virtual bool supportsInitData(const String&, const SharedBuffer&) const = 0;
    virtual RefPtr<SharedBuffer> sanitizeResponse(const SharedBuffer&) const = 0;
    virtual std::optional<String> sanitizeSessionId(const String&) const = 0;

protected:
    WEBCORE_EXPORT CDMPrivate();
};

// The lists of a configuration that the configuration algorithm (EMEConfiguration.swift) reads and makes.
enum class CDMConfigurationList : uint8_t {
    InitDataTypes,
    AudioCapabilities,
    VideoCapabilities,
    SessionTypes,
};

// What the configuration algorithm asks of an entry of a candidate configuration.
enum class CDMConfigurationFact : uint8_t {
    InitDataTypeIsEmpty,
    InitDataTypeIsSupported,
    ContentTypeIsEmpty,
    ContentTypeIsSupported,
    RobustnessIsEmpty,
    RobustnessIsSupported,
};

// What the configuration algorithm asks a CDM of a configuration.
enum class CDMConfigurationQuestion : uint8_t {
    SupportsConfiguration,
    SupportsConfigurationWithRestrictions,
    SupportsSessionType,
    DistinctiveIdentifiersAreUniquePerOriginAndClearable,
};

enum class CDMConfigurationRequirementQuestion : uint8_t {
    DistinctiveIdentifiers,
    PersistentState,
};

// Whether a content type is a valid MIME type whose only parameter, if any, is "codecs", whose container is strictly
// audio or video (or an HLS playlist), and which MediaPlayer may support, from a URL or Media Source.
WEBCORE_EXPORT bool cdmSupportsContentType(const String& contentType, bool isVideo);

// What CDMPrivate::getSupportedConfiguration() hands the configuration algorithm (EMEConfiguration.swift): its CDM's
// answers about a candidate configuration's entries and about the configurations it makes of them, named by their
// indices, and the configuration it supports.
class CDMSupportedConfigurationQuery : public RefCounted<CDMSupportedConfigurationQuery> {
    WTF_MAKE_TZONE_ALLOCATED(CDMSupportedConfigurationQuery);
public:
    static Ref<CDMSupportedConfigurationQuery> create(const CDMPrivate&, CDMKeySystemConfiguration&& candidate);

    size_t count(CDMConfigurationList) const;
    bool fact(CDMConfigurationFact, bool isVideo, size_t index) const;
    CDMSessionType sessionType(size_t index) const;
    CDMRequirement distinctiveIdentifier() const { return m_candidate.distinctiveIdentifier; }
    CDMRequirement persistentState() const { return m_candidate.persistentState; }

    // The configuration that the questions are about, or that is supported.
    void startConfiguration(CDMRequirement distinctiveIdentifier, CDMRequirement persistentState);
    void addEntry(CDMConfigurationList, size_t index);
    void addSessionType(CDMSessionType);

    bool answer(CDMConfigurationQuestion, CDMSessionType, bool distinctiveIdentifierDenied, bool persistentStateDenied) const;
    CDMRequirement requirement(CDMConfigurationRequirementQuestion, bool distinctiveIdentifierDenied, bool persistentStateDenied) const;

    void setSupported() { m_supported = true; }
    std::optional<CDMKeySystemConfiguration> takeSupportedConfiguration();

#ifdef __swift__
    // FIXME: rdar://165684636 means we have to define these at this level of the type hierarchy.
    SWIFT_UNSAFE void ref() const { RefCounted<CDMSupportedConfigurationQuery>::ref(); }
    SWIFT_UNSAFE void deref() const { RefCounted<CDMSupportedConfigurationQuery>::deref(); }
#endif

private:
    CDMSupportedConfigurationQuery(const CDMPrivate&, CDMKeySystemConfiguration&&);

    const Vector<CDMMediaCapability>& capabilities(bool isVideo) const LIFETIME_BOUND;

    const CheckedRef<const CDMPrivate> m_cdm;
    const CDMKeySystemConfiguration m_candidate;
    const Vector<String> m_supportedInitDataTypes;
    const Vector<String> m_supportedRobustnesses;
    CDMKeySystemConfiguration m_configuration;
    bool m_supported { false };
} DERIVED_CLASS_SWIFT_SHARED_REFERENCE(.ref, .deref);

#if PLATFORM(COCOA)

// A C++ CDM, for Swift: the CDM of the first registered factory that supports the key system, as its own client.
class SWIFT_SHARED_REFERENCE(.ref, .deref) SWIFT_RETURNED_AS_UNRETAINED_BY_DEFAULT CDMPrivateClientSwiftAdapter final : public RefCounted<CDMPrivateClientSwiftAdapter>, private CDMPrivateClient {
    WTF_MAKE_TZONE_ALLOCATED_EXPORT(CDMPrivateClientSwiftAdapter, WEBCORE_EXPORT);
public:
    // Null if no CDM supports the key system.
    WEBCORE_EXPORT static CDMPrivateClientSwiftAdapter* WTF_NULLABLE create(const String& keySystem, const String& mediaKeysHashSalt, const Logger&) SWIFT_RETURNS_RETAINED;
    WEBCORE_EXPORT ~CDMPrivateClientSwiftAdapter();
    SWIFT_UNSAFE void ref() const { RefCounted::ref(); }
    SWIFT_UNSAFE void deref() const { RefCounted::deref(); }

    // Null if the CDM makes none.
    WEBCORE_EXPORT CDMInstance* WTF_NULLABLE createInstance() SWIFT_RETURNS_RETAINED;
    void loadAndInitialize() { m_private->loadAndInitialize(); }
    WEBCORE_EXPORT void setLogIdentifier(uint64_t);
    uint64_t logIdentifier() const { return m_logIdentifier; }
#if !RELEASE_LOG_DISABLED
    const Logger& logger() const final { return m_logger; }
#endif

private:
    explicit CDMPrivateClientSwiftAdapter(const Logger&);

    const Ref<const Logger> m_logger;
    std::unique_ptr<CDMPrivate> m_private;
    uint64_t m_logIdentifier { 0 };
};

// A CDM instance whose client is a Swift CDMInstanceClientDelegate, which CDMSupportedConfiguration.swift gives it. Each
// call is on the main thread.
class SWIFT_SHARED_REFERENCE(refCDMInstanceClientSwiftAdapter, derefCDMInstanceClientSwiftAdapter) SWIFT_RETURNED_AS_UNRETAINED_BY_DEFAULT SWIFT_PRIVATE_FILEID("WebCore/CDMSupportedConfiguration.swift") CDMInstanceClientSwiftAdapter final : public CDMInstanceClient, public RefCounted<CDMInstanceClientSwiftAdapter> {
    WTF_MAKE_TZONE_ALLOCATED_EXPORT(CDMInstanceClientSwiftAdapter, WEBCORE_EXPORT);
public:
    // Takes over `delegateBox`, a retained Swift delegate box.
    SWIFT_UNSAFE static CDMInstanceClientSwiftAdapter* WTF_NONNULL create(CDMPrivateClientSwiftAdapter&, CDMInstance&, uintptr_t delegateBox) SWIFT_RETURNS_RETAINED;
    WEBCORE_EXPORT ~CDMInstanceClientSwiftAdapter();
    SWIFT_UNSAFE void ref() const final { RefCounted::ref(); }
    SWIFT_UNSAFE void deref() const final { RefCounted::deref(); }

    CDMInstance& instance() const { return m_instance; }
    String keySystem() const { return m_instance->keySystem(); }

private:
    CDMInstanceClientSwiftAdapter(CDMPrivateClientSwiftAdapter&, CDMInstance&, uintptr_t delegateBox);

    void unrequestedInitializationDataReceived(const String& type, Ref<SharedBuffer>&& initData) final { didReceiveUnrequestedInitializationData(type, initData.get()); }
#if !RELEASE_LOG_DISABLED
    const Logger& logger() const final { return m_logger; }
    uint64_t logIdentifier() const final { return m_logIdentifier; }
#endif

    SWIFT_MAIN_ACTOR void didReceiveUnrequestedInitializationData(String type, SharedBuffer&);
    SWIFT_UNSAFE static void releaseDelegateBox(uintptr_t);

    const Ref<CDMInstance> m_instance;
    const uintptr_t m_delegateBox;
#if !RELEASE_LOG_DISABLED
    const Ref<const Logger> m_logger;
    const uint64_t m_logIdentifier;
#endif
};

#endif // PLATFORM(COCOA)

}

// Not members: newer Swift compilers find a cycle in looking up a member of a class with a private file ID.
#if PLATFORM(COCOA)
inline void refCDMInstanceClientSwiftAdapter(WebCore::CDMInstanceClientSwiftAdapter* WTF_NONNULL adapter) { adapter->ref(); }
inline void derefCDMInstanceClientSwiftAdapter(WebCore::CDMInstanceClientSwiftAdapter* WTF_NONNULL adapter) { adapter->deref(); }
#endif

IGNORE_CLANG_WARNINGS_END

#endif
