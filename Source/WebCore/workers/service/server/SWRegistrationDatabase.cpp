/*
 * Copyright (C) 2023 Apple Inc. All rights reserved.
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
#include "SWRegistrationDatabase.h"

#include "ClientOrigin.h"
#include "Logging.h"
#include "SQLiteFileSystem.h"
#include "SWRegistrationDatabaseRecords.h"
#include "SWScriptStorage.h"
#include "ServiceWorkerContextData.h"
#include "ServiceWorkerRegistrationKey.h"
#include <sqlite3.h>
#include <wtf/Scope.h>
#include <wtf/TZoneMallocInlines.h>
#include <wtf/text/MakeString.h>

namespace WebCore {

WTF_MAKE_TZONE_ALLOCATED_IMPL(SWRegistrationDatabase);

static constexpr auto scriptVersion = "V1"_s;

String SWRegistrationDatabase::databaseFilePath(const String& directory)
{
    if (directory.isEmpty())
        return emptyString();

    return FileSystem::pathByAppendingComponent(directory, makeString("ServiceWorkerRegistrations-"_s, SWRegistrationDatabase::schemaVersion, ".sqlite3"_s));
}

static String scriptDirectoryPath(const String& directory)
{
    if (directory.isEmpty())
        return emptyString();

    return FileSystem::pathByAppendingComponent(directory, "Scripts"_s);
}

static String scriptVersionDirectoryPath(const String& directory)
{
    auto scriptDirectory = scriptDirectoryPath(directory);
    if (scriptDirectory.isEmpty())
        return emptyString();

    return FileSystem::pathByAppendingComponent(scriptDirectory, scriptVersion);
}

static ASCIILiteral convertUpdateViaCacheToString(ServiceWorkerUpdateViaCache update)
{
    switch (update) {
    case ServiceWorkerUpdateViaCache::Imports:
        return "Imports"_s;
    case ServiceWorkerUpdateViaCache::All:
        return "All"_s;
    case ServiceWorkerUpdateViaCache::None:
        return "None"_s;
    }

    RELEASE_ASSERT_NOT_REACHED();
}

static ASCIILiteral convertWorkerTypeToString(WorkerType workerType)
{
    switch (workerType) {
    case WorkerType::Classic:
        return "Classic"_s;
    case WorkerType::Module:
        return "Module"_s;
    }

    RELEASE_ASSERT_NOT_REACHED();
}

SWRegistrationDatabase::SWRegistrationDatabase(const String& path)
    : m_directory(path)
{
    ASSERT(!isMainRunLoop());
    ASSERT(!m_directory.isEmpty());
}

SWRegistrationDatabase::~SWRegistrationDatabase()
{
    close();
}

void SWRegistrationDatabase::close()
{
    assertIsCurrent(m_ownerQueue);

    m_connection = nullptr;
    m_scriptStorage = nullptr;
}

SWScriptStorage& SWRegistrationDatabase::scriptStorage()
{
    if (!m_scriptStorage)
        m_scriptStorage = makeUnique<SWScriptStorage>(scriptVersionDirectoryPath(m_directory));
        
    return *m_scriptStorage;
}

bool SWRegistrationDatabase::prepareDatabase(ShouldCreateIfNotExists shouldCreateIfNotExists)
{
    if (RefPtr connection = m_connection; connection && connection->isOpen())
        return true;

    if (m_directory.isEmpty())
        return false;

    auto databasePath = databaseFilePath(m_directory);
    bool databaseExists = FileSystem::fileExists(databasePath);
    if (shouldCreateIfNotExists == ShouldCreateIfNotExists::No && !databaseExists)
        return true;

    Ref connection = SQLiteConnection::create();
    m_connection = connection.ptr();
    FileSystem::makeAllDirectories(m_directory);
    auto result = SWRegistrationDatabaseStatements::prepareConnection(connection, m_directory, databasePath, databaseExists);
    if (result == SWRegistrationPrepareResult::Failed)
        m_connection = nullptr;
    return result == SWRegistrationPrepareResult::Ready;
}

std::optional<Vector<ServiceWorkerContextData>> SWRegistrationDatabase::importRegistrations()
{
    auto result = importRegistrationsImpl();
    if (result && result->isEmpty() && m_connection)
        deleteAllFiles();

    return result;
}

std::optional<Vector<ServiceWorkerContextData>> SWRegistrationDatabase::importRegistrationsImpl()
{
    if (!prepareDatabase(ShouldCreateIfNotExists::No))
        return std::nullopt;

    RefPtr connection = m_connection;
    if (!connection) {
        deleteAllFiles();
        return Vector<ServiceWorkerContextData> { };
    }

    return SWRegistrationDatabaseStatements::selectRecords(*connection).takeResult();
}

std::optional<Vector<ServiceWorkerContextData>> SWRegistrationDatabase::importRegistrations(const SecurityOriginData& topOrigin)
{
    auto result = importRegistrationsImpl(topOrigin);
    if (result && result->isEmpty() && m_connection) {
        // No registrations for this origin; clean up the database file if it has no records for any origin.
        if (auto count = recordsCount(); count && !count.value())
            deleteAllFiles();
    }

    return result;
}

std::optional<Vector<ServiceWorkerContextData>> SWRegistrationDatabase::importRegistrationsImpl(const SecurityOriginData& topOrigin)
{
    if (!prepareDatabase(ShouldCreateIfNotExists::No))
        return std::nullopt;

    RefPtr connection = m_connection;
    if (!connection) {
        deleteAllFiles();
        return Vector<ServiceWorkerContextData> { };
    }

    return SWRegistrationDatabaseStatements::selectRecords(*connection, topOrigin.databaseIdentifier()).takeResult();
}

std::optional<HashSet<ClientOrigin>> SWRegistrationDatabase::importOrigins()
{
    auto result = importOriginsImpl();

    // Clean up the database file if it exists but contains no registrations.
    if (result && result->isEmpty() && m_connection)
        deleteAllFiles();

    return result;
}

std::optional<HashSet<ClientOrigin>> SWRegistrationDatabase::importOriginsImpl()
{
    if (!prepareDatabase(ShouldCreateIfNotExists::No))
        return std::nullopt;

    RefPtr connection = m_connection;
    if (!connection) {
        deleteAllFiles();
        return HashSet<ClientOrigin> { };
    }

    return SWRegistrationDatabaseStatements::selectOrigins(*connection).takeResult();
}

std::optional<Vector<ServiceWorkerScripts>> SWRegistrationDatabase::updateRegistrations(const Vector<ServiceWorkerContextData>& registrationsToUpdate, const Vector<ServiceWorkerRegistrationKey>& registrationsToDelete)
{
    auto result = updateRegistrationsImpl(registrationsToUpdate, registrationsToDelete);
    if (auto count = recordsCount()) {
        if (!count.value())
            deleteAllFiles();
    }

    return result;
}

std::optional<Vector<ServiceWorkerScripts>> SWRegistrationDatabase::updateRegistrationsImpl(const Vector<ServiceWorkerContextData>& registrationsToUpdate, const Vector<ServiceWorkerRegistrationKey>& registrationsToDelete)
{
    if (!prepareDatabase(ShouldCreateIfNotExists::Yes))
        return std::nullopt;

    Ref connection = *m_connection;
    constexpr bool immediate = true;
    auto handle = connection->beginTransaction(immediate);
    auto rollback = makeScopeExit([&] {
        connection->rollback(handle);
    });

    for (auto& registration : registrationsToDelete) {
        if (!SWRegistrationDatabaseStatements::deleteRecord(connection, registration.toDatabaseKey()))
            return std::nullopt;
        scriptStorage().clear(registration);
    }

    for (auto&& data : registrationsToUpdate) {
        ASSERT_WITH_MESSAGE(!data.serviceWorkerPageIdentifier, "We should not be saving extensions service workers to disk");
        if (!SWRegistrationDatabaseStatements::insertRecord(connection, data.registration.key.toDatabaseKey(), data.registration.scopeURL.protocolHostAndPort(), data.registration.scopeURL.path().toString(), data.registration.key.topOrigin().databaseIdentifier(), data.registration.lastUpdateTime.secondsSinceEpoch().value(), convertUpdateViaCacheToString(data.registration.updateViaCache), data.scriptURL.string(), convertWorkerTypeToString(data.workerType), data.referrerPolicy, SWRegistrationRecordRow::encode(data)))
            return std::nullopt;
    }

    rollback.release();
    if (connection->commit(handle) != SQLITE_OK)
        connection->rollback(handle);
    RELEASE_LOG(ServiceWorker, "SWRegistrationDatabase::updateRegistrations added/updated %zu registrations and removed %zu registrations", registrationsToUpdate.size(), registrationsToDelete.size());

    for (auto& registrationKey : registrationsToDelete)
        scriptStorage().clear(registrationKey);

    Vector<ServiceWorkerScripts> result;
    for (auto& data : registrationsToUpdate) {
        auto mainScript = scriptStorage().store(data.registration.key, data.scriptURL, data.script);
        if (!mainScript)
            continue;
        MemoryCompactRobinHoodHashMap<URL, ScriptBuffer> importedScripts;
        
        for (auto& [scriptURL, script] : data.scriptResourceMap) {
            auto importedScript = scriptStorage().store(data.registration.key, scriptURL, script.script);
            if (importedScript)
                importedScripts.add(scriptURL, importedScript);
        }
        result.append(ServiceWorkerScripts { data.serviceWorkerIdentifier, WTF::move(mainScript), WTF::move(importedScripts) });
    }

    return result;
}

std::optional<uint64_t> SWRegistrationDatabase::recordsCount()
{
    RefPtr connection = m_connection;
    if (!connection)
        return std::nullopt;

    return SWRegistrationDatabaseStatements::recordsCount(*connection);
}

void SWRegistrationDatabase::deleteAllFiles()
{
    close();
    SQLiteFileSystem::deleteDatabaseFile(databaseFilePath(m_directory));
    FileSystem::deleteNonEmptyDirectory(scriptDirectoryPath(m_directory));
    FileSystem::deleteEmptyDirectory(m_directory);
}

std::optional<ServiceWorkerScripts> SWRegistrationDatabase::retrieveWorkerScripts(ServiceWorkerIdentifier identifier, const ServiceWorkerRegistrationKey& registrationKey, const URL& mainScriptURL, const Vector<URL>& importedScriptURLs)
{
    auto mainScript = scriptStorage().retrieve(registrationKey, mainScriptURL);
    if (!mainScript) {
        RELEASE_LOG_ERROR(ServiceWorker, "SWRegistrationDatabase::retrieveWorkerScripts failed to retrieve main script from disk for service worker %" PRIu64, identifier.toUInt64());
        return std::nullopt;
    }

    MemoryCompactRobinHoodHashMap<URL, ScriptBuffer> importedScripts;
    for (auto& scriptURL : importedScriptURLs) {
        auto script = scriptStorage().retrieve(registrationKey, scriptURL);
        if (!script) {
            RELEASE_LOG_ERROR(ServiceWorker, "SWRegistrationDatabase::retrieveWorkerScripts failed to retrieve imported script from disk for service worker %" PRIu64, identifier.toUInt64());
            return std::nullopt;
        }
        importedScripts.add(scriptURL, WTF::move(script));
    }

    return ServiceWorkerScripts { identifier, WTF::move(mainScript), WTF::move(importedScripts) };
}

} // namespace WebCore
