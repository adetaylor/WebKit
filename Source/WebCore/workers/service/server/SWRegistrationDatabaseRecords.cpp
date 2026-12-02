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

#include "config.h"
#include "SWRegistrationDatabaseRecords.h"

#include "ClientOrigin.h"
#include "ContentSecurityPolicyResponseHeaders.h"
#include "CrossOriginEmbedderPolicy.h"
#include "Logging.h"
#include "SWRegistrationDatabase.h"
#include "ServiceWorkerClientData.h"
#include "ServiceWorkerContextData.h"
#include "ServiceWorkerRegistrationKey.h"
#include "WebCorePersistentCoders.h"
#include "WorkerType.h"
#include <wtf/TZoneMallocInlines.h>
#include <wtf/persistence/PersistentCoders.h>
#include <wtf/persistence/PersistentDecoder.h>

namespace WebCore {

static std::optional<ServiceWorkerUpdateViaCache> convertStringToUpdateViaCache(const String& update)
{
    if (update == "Imports"_s)
        return ServiceWorkerUpdateViaCache::Imports;
    if (update == "All"_s)
        return ServiceWorkerUpdateViaCache::All;
    if (update == "None"_s)
        return ServiceWorkerUpdateViaCache::None;

    return std::nullopt;
}

static std::optional<WorkerType> convertStringToWorkerType(const String& type)
{
    if (type == "Classic"_s)
        return WorkerType::Classic;
    if (type == "Module"_s)
        return WorkerType::Module;

    return std::nullopt;
}

static HashMap<URL, ImportedScriptAttributes> stripScriptSources(const MemoryCompactRobinHoodHashMap<URL, ServiceWorkerContextData::ImportedScript>& map)
{
    HashMap<URL, ImportedScriptAttributes> mapWithoutScripts;
    for (auto& pair : map)
        mapWithoutScripts.add(pair.key, ImportedScriptAttributes { pair.value.responseURL, pair.value.mimeType });
    return mapWithoutScripts;
}

struct SWRegistrationRecordSet::Impl {
    WTF_MAKE_TZONE_ALLOCATED_INLINE(Impl);
public:
    Vector<ServiceWorkerContextData> registrations;
};

SWRegistrationRecordSet::SWRegistrationRecordSet()
    : m_impl(makeUniqueRef<Impl>())
{
}

SWRegistrationRecordSet::SWRegistrationRecordSet(SWRegistrationRecordSet&&) = default;

SWRegistrationRecordSet::~SWRegistrationRecordSet() = default;

void SWRegistrationRecordSet::append(const String& keyColumn, const String& originColumn, const String& scopePathColumn, const String& topOriginColumn,
    double lastUpdateCheckTimeColumn, const String& updateViaCacheColumn, const String& scriptURLColumn, const String& workerTypeColumn,
    NOESCAPE std::span<const uint8_t> contentSecurityPolicyDataSpan, NOESCAPE std::span<const uint8_t> coepDataSpan,
    const String& referrerPolicy, NOESCAPE std::span<const uint8_t> scriptResourceMapDataSpan,
    NOESCAPE std::span<const uint8_t> certificateInfoDataSpan, NOESCAPE std::span<const uint8_t> navigationPreloadStateDataSpan,
    NOESCAPE std::span<const uint8_t> routesDataSpan)
{
    auto key = ServiceWorkerRegistrationKey::fromDatabaseKey(keyColumn);
    if (!key) {
        RELEASE_LOG_ERROR(ServiceWorker, "SWRegistrationDatabase::importRegistrations failed to decode service worker registration key");
        return;
    }

    auto originURL = URL { originColumn };
    auto scopeURL = URL { originURL, scopePathColumn };
    auto topOrigin = SecurityOriginData::fromDatabaseIdentifier(topOriginColumn);
    auto lastUpdateCheckTime = WallTime::fromRawSeconds(lastUpdateCheckTimeColumn);
    auto updateViaCache = convertStringToUpdateViaCache(updateViaCacheColumn);
    auto scriptURL = URL { scriptURLColumn };
    auto workerType = convertStringToWorkerType(workerTypeColumn);

    std::optional<ContentSecurityPolicyResponseHeaders> contentSecurityPolicy;
    if (contentSecurityPolicyDataSpan.size()) {
        WTF::Persistence::Decoder cspDecoder(contentSecurityPolicyDataSpan);
        cspDecoder >> contentSecurityPolicy;
        if (!contentSecurityPolicy) {
            RELEASE_LOG_ERROR(ServiceWorker, "SWRegistrationDatabase::importRegistrations failed to decode contentSecurityPolicy");
            return;
        }
    }

    std::optional<CrossOriginEmbedderPolicy> coep;
    if (coepDataSpan.size()) {
        WTF::Persistence::Decoder coepDecoder(coepDataSpan);
        coepDecoder >> coep;
        if (!coep) {
            RELEASE_LOG_ERROR(ServiceWorker, "SWRegistrationDatabase::importRegistrations failed to decode crossOriginEmbedderPolicy");
            return;
        }
    }

    MemoryCompactRobinHoodHashMap<URL, ServiceWorkerContextData::ImportedScript> scriptResourceMap;
    if (scriptResourceMapDataSpan.size()) {
        WTF::Persistence::Decoder scriptResourceMapDecoder(scriptResourceMapDataSpan);
        std::optional<HashMap<URL, ImportedScriptAttributes>> scriptResourceMapWithoutScripts;
        scriptResourceMapDecoder >> scriptResourceMapWithoutScripts;
        if (!scriptResourceMapWithoutScripts) {
            RELEASE_LOG_ERROR(ServiceWorker, "SWRegistrationDatabase::importRegistrations failed to decode scriptResourceMapWithoutScripts");
            return;
        }
        for (auto& [url, attrs] : *scriptResourceMapWithoutScripts)
            scriptResourceMap.add(WTF::move(url), ServiceWorkerContextData::ImportedScript { ScriptBuffer(), WTF::move(attrs.responseURL), WTF::move(attrs.mimeType) });
    }

    std::optional<CertificateInfo> certificateInfo;
    WTF::Persistence::Decoder certificateInfoDecoder(certificateInfoDataSpan);
    certificateInfoDecoder >> certificateInfo;
    if (!certificateInfo) {
        RELEASE_LOG_ERROR(ServiceWorker, "SWRegistrationDatabase::importRegistrations failed to decode certificateInfo");
        return;
    }

    std::optional<NavigationPreloadState> navigationPreloadState;

    WTF::Persistence::Decoder navigationPreloadStateDecoder(navigationPreloadStateDataSpan);
    navigationPreloadStateDecoder >> navigationPreloadState;
    if (!navigationPreloadState) {
        RELEASE_LOG_ERROR(ServiceWorker, "SWRegistrationDatabase::importRegistrations failed to decode navigationPreloadState");
        return;
    }

    std::optional<Vector<ServiceWorkerRoute>> routes;

    if (routesDataSpan.size()) {
        WTF::Persistence::Decoder routesDecoder(routesDataSpan);
        routesDecoder >> routes;
        if (!routes) {
            RELEASE_LOG_ERROR(ServiceWorker, "SWRegistrationDatabase::importRegistrations failed to decode routes");
            return;
        }
    } else
        routes = Vector<ServiceWorkerRoute> { };

    // Validate the input for this registration.
    // If any part of this input is invalid, let's skip this registration.
    // FIXME: Should we return an error skipping *all* registrations?
    if (!originURL.isValid() || !topOrigin || !updateViaCache || !scriptURL.isValid() || !workerType || !scopeURL.isValid()) {
        RELEASE_LOG_ERROR(ServiceWorker, "SWRegistrationDatabase::importRegistrations failed to decode part of the registration");
        return;
    }
    if (key->topOrigin() != *topOrigin) {
        RELEASE_LOG_ERROR(ServiceWorker, "SWRegistrationDatabase::importRegistrations found inconsistent registration");
        return;
    }

    auto workerIdentifier = ServiceWorkerIdentifier::generate();
    auto registrationIdentifier = ServiceWorkerRegistrationIdentifier::generate();
    auto serviceWorkerData = ServiceWorkerData { workerIdentifier, registrationIdentifier, scriptURL, ServiceWorkerState::Activated, *workerType };
    auto registration = ServiceWorkerRegistrationData { WTF::move(*key), registrationIdentifier, WTF::move(scopeURL), *updateViaCache, lastUpdateCheckTime, std::nullopt, std::nullopt, WTF::move(serviceWorkerData) };
    auto contextData = ServiceWorkerContextData { std::nullopt, WTF::move(registration), workerIdentifier, ScriptBuffer(), WTF::move(*certificateInfo), WTF::move(*contentSecurityPolicy), WTF::move(*coep), referrerPolicy, WTF::move(scriptURL), *workerType, true, LastNavigationWasAppInitiated::Yes, WTF::move(scriptResourceMap), std::nullopt, WTF::move(*navigationPreloadState), WTF::move(*routes), std::nullopt };

    m_impl->registrations.append(WTF::move(contextData));
}

std::optional<Vector<ServiceWorkerContextData>> SWRegistrationRecordSet::takeResult()
{
    if (m_failed)
        return std::nullopt;
    return std::exchange(m_impl->registrations, { });
}

struct SWRegistrationOriginSet::Impl {
    WTF_MAKE_TZONE_ALLOCATED_INLINE(Impl);
public:
    HashSet<ClientOrigin> origins;
};

SWRegistrationOriginSet::SWRegistrationOriginSet()
    : m_impl(makeUniqueRef<Impl>())
{
}

SWRegistrationOriginSet::SWRegistrationOriginSet(SWRegistrationOriginSet&&) = default;

SWRegistrationOriginSet::~SWRegistrationOriginSet() = default;

void SWRegistrationOriginSet::append(const String& topOriginColumn, const String& originColumn)
{
    auto topOrigin = SecurityOriginData::fromDatabaseIdentifier(topOriginColumn);
    if (!topOrigin)
        return;
    auto clientOrigin = SecurityOriginData::fromURL(URL { originColumn });
    m_impl->origins.add(ClientOrigin { WTF::move(*topOrigin), WTF::move(clientOrigin) });
}

std::optional<HashSet<ClientOrigin>> SWRegistrationOriginSet::takeResult()
{
    if (m_failed)
        return std::nullopt;
    return std::exchange(m_impl->origins, { });
}

SWRegistrationRecordRow SWRegistrationRecordRow::encode(const ServiceWorkerContextData& data)
{
    WTF::Persistence::Encoder cspEncoder;
    cspEncoder << data.contentSecurityPolicy;
    WTF::Persistence::Encoder coepEncoder;
    coepEncoder << data.crossOriginEmbedderPolicy;
    // We don't actually encode the script sources to the database. They will be stored separately in the ScriptStorage.
    // As a result, we need to strip the script sources here before encoding the scriptResourceMap.
    WTF::Persistence::Encoder scriptResourceMapEncoder;
    scriptResourceMapEncoder << stripScriptSources(data.scriptResourceMap);
    WTF::Persistence::Encoder certificateInfoEncoder;
    certificateInfoEncoder << data.certificateInfo;
    WTF::Persistence::Encoder navigationPreloadStateEncoder;
    navigationPreloadStateEncoder << data.navigationPreloadState;

    WTF::Persistence::Encoder routesEncoder;
    routesEncoder << data.routes;

    SWRegistrationRecordRow row;
    row.m_contentSecurityPolicy = cspEncoder.span();
    row.m_crossOriginEmbedderPolicy = coepEncoder.span();
    row.m_scriptResourceMap = scriptResourceMapEncoder.span();
    row.m_certificateInfo = certificateInfoEncoder.span();
    row.m_navigationPreloadState = navigationPreloadStateEncoder.span();
    row.m_routes = routesEncoder.span();
    return row;
}

SWRegistrationRecordRow::SWRegistrationRecordRow(SWRegistrationRecordRow&&) = default;

SWRegistrationRecordRow::~SWRegistrationRecordRow() = default;

} // namespace WebCore
