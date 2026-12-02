/*
 * Copyright (C) 2024 Igalia, S.L. All rights reserved.
 * Copyright (C) 2025 Apple Inc. All rights reserved.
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
#include "WebExtensionSQLiteStore.h"

#include "APIError.h"
#include "Logging.h"
#include <sqlite3.h>
#include <wtf/CrossThreadCopier.h>
#include <wtf/FileSystem.h>
#include <wtf/MainThread.h>
#include <wtf/TZoneMallocInlines.h>
#include <wtf/text/MakeString.h>

#if ENABLE(WK_WEB_EXTENSIONS)

namespace WebKit {

static constexpr auto WebExtensionSQLiteErrorDomain = "com.apple.WebKit.SQLite"_s;
static constexpr auto WebExtensionSQLiteInMemoryDatabasePath = ":memory:"_s;

WTF_MAKE_TZONE_ALLOCATED_IMPL(WebExtensionSQLiteStore);

WebExtensionSQLiteStore::WebExtensionSQLiteStore(const String& uniqueIdentifier, const String& directory, bool useInMemoryDatabase)
    : m_uniqueIdentifier(uniqueIdentifier)
    , m_directory(URL(URL("file:"_s), directory))
    , m_connection(WebCore::SQLiteConnection::create())
    , m_queue(WorkQueue::create("com.apple.WebKit.WKWebExtensionSQLiteStore"_s))
    , m_useInMemoryDatabase(useInMemoryDatabase)
{
}

void WebExtensionSQLiteStore::close()
{
    if (!m_isDatabaseOpen)
        return;

    if (isMainRunLoop()) {
        m_queue->dispatchSync([connection = m_connection.copyRef()] {
            connection->close();
        });

        return;
    }

    assertIsCurrent(queue());
    m_connection->close();
}

void WebExtensionSQLiteStore::deleteDatabase(CompletionHandler<void(const String& errorMessage)>&& completionHandler)
{
    m_queue->dispatch([protectedThis = Ref { *this }, completionHandler = WTF::move(completionHandler)]() mutable {
        auto deleteDatabaseErrorMessage = protectedThis->deleteDatabase();
        WorkQueue::mainSingleton().dispatch([deleteDatabaseErrorMessage = crossThreadCopy(deleteDatabaseErrorMessage), completionHandler = WTF::move(completionHandler)]() mutable {
            completionHandler(deleteDatabaseErrorMessage);
        });
    });
}

// MARK: Database Management

bool WebExtensionSQLiteStore::openDatabaseIfNecessary(String& outErrorMessage, bool createIfNecessary)
{
    assertIsCurrent(queue());

    if (isDatabaseOpen()) {
        outErrorMessage = nullString();
        return true;
    }

    outErrorMessage = openDatabase(databaseURL(), createIfNecessary, true);
    return isDatabaseOpen();
}

URL WebExtensionSQLiteStore::inMemoryDatabaseURL()
{
    return URL("file::memory:"_s);
}

bool WebExtensionSQLiteStore::openConnection(const URL& databaseURL, bool createIfNecessary, RefPtr<API::Error>& outError)
{
    bool inMemory = databaseURL == inMemoryDatabaseURL();
    if (!inMemory) {
        ASSERT(!databaseURL.isEmpty());

        auto directory = databaseURL.truncatedForUseAsBase().fileSystemPath();
        if (!FileSystem::makeAllDirectories(directory) || FileSystem::fileType(directory) != FileSystem::FileType::Directory) {
            RELEASE_LOG_ERROR(Extensions, "Unable to create parent folder for database at path: %s", makeUTF8CString(databaseURL.fileSystemPath()));
            outError = API::Error::create({ WebExtensionSQLiteErrorDomain, SQLITE_CANTOPEN, databaseURL, WebCore::SQLiteConnection::errorString(SQLITE_CANTOPEN) });
            return false;
        }
    }

    int result = WebCore::SQLiteConnection::initializeSQLiteOnCurrentThread();
    if (result == SQLITE_OK)
        result = openSQLiteDatabase(inMemory ? String { WebExtensionSQLiteInMemoryDatabasePath } : databaseURL.fileSystemPath(), createIfNecessary);
    if (result == SQLITE_OK)
        return true;

    if (result == SQLITE_CANTOPEN && !createIfNecessary)
        return false;

    outError = API::Error::create({ WebExtensionSQLiteErrorDomain, result, databaseURL, WebCore::SQLiteConnection::errorString(result) });
    return false;
}

String WebExtensionSQLiteStore::openDatabase(const URL& databaseURL, bool createIfNecessary, bool deleteDatabaseFileOnError)
{
    assertIsCurrent(queue());
    ASSERT(!isDatabaseOpen());

    bool usingDatabaseFile = !m_useInMemoryDatabase;

    if (usingDatabaseFile) {
        if (!FileSystem::makeAllDirectories(m_directory.fileSystemPath()) || FileSystem::fileType(m_directory.fileSystemPath()) != FileSystem::FileType::Directory) {
            RELEASE_LOG_ERROR(Extensions, "Failed to create extension storage directory for extension %s", makeUTF8CString(m_uniqueIdentifier));
            return "Failed to create extension storage directory."_s;
        }
    }

    m_isDatabaseOpen = true;
    m_savepoints.clear();

    // FIXME: rdar://87898825 (unlimitedStorage: Allow the SQLite database to be opened as SQLiteDatabaseAccessTypeReadOnly if the request is to calculate storage size).
    RefPtr<API::Error> error;
    if (!openConnection(databaseURL, createIfNecessary, error)) {
        if (!error && !createIfNecessary) {
            // The file didn't exist and we were not asked to create it.
            m_isDatabaseOpen = false;
            return nullString();
        }

        if (error)
            RELEASE_LOG_ERROR(Extensions, "Failed to open database for extension %s: %s", makeUTF8CString(m_uniqueIdentifier), makeUTF8CString(error->localizedDescription()));

        if (usingDatabaseFile && deleteDatabaseFileOnError)
            return deleteDatabaseFileAtURL(databaseURL, true);

        m_connection->close();
        m_isDatabaseOpen = false;

        return "Failed to open extension storage database."_s;
    }

    // Enable write-ahead logging to minimize the impact of SQLite's disk I/O.
    if (!enableWAL()) {
        if (usingDatabaseFile && deleteDatabaseFileOnError)
            return deleteDatabaseFileAtURL(databaseURL, true);

        m_connection->close();
        m_isDatabaseOpen = false;

        return "Failed to open extension storage database."_s;
    }

    return handleSchemaVersioning(deleteDatabaseFileOnError);
}

bool WebExtensionSQLiteStore::isDatabaseOpen()
{
    assertIsCurrent(queue());
    return m_isDatabaseOpen;
}

String WebExtensionSQLiteStore::deleteDatabaseFileAtURL(const URL& databaseURL, bool reopenDatabase)
{
    assertIsCurrent(queue());
    ASSERT(!m_useInMemoryDatabase);

    String errorMessage;
    if (isDatabaseOpen()) {
        if (m_connection->close() != SQLITE_OK)
            errorMessage = "Failed to close extension storage database"_s;
        m_isDatabaseOpen = false;
    }

    String databaseFilePath = databaseURL.fileSystemPath();
    static constexpr std::array<ASCIILiteral, 2> databaseFileSuffixes { "-shm"_s, "-wal"_s };

    // -shm and -wal files may not exist, so don't report errors for those.
    for (auto& suffix : databaseFileSuffixes)
        FileSystem::deleteFile(makeString(databaseFilePath, suffix));

    if (FileSystem::fileExists(databaseFilePath) && !FileSystem::deleteFile(databaseFilePath)) {
        RELEASE_LOG_ERROR(Extensions, "Failed to delete database for extension %s", makeUTF8CString(m_uniqueIdentifier));
        return "Failed to delete extension storage database file."_s;
    }

    if (!reopenDatabase) {
        m_isDatabaseOpen = false;
        return errorMessage;
    }

    // Only try to recover from errors opening the database by deleting the file once.
    return openDatabase(databaseURL, true, false);
}

String WebExtensionSQLiteStore::deleteDatabaseIfEmpty()
{
    assertIsCurrent(queue());
    if (!isDatabaseEmpty())
        return nullString();

    return deleteDatabase();
}

String WebExtensionSQLiteStore::deleteDatabase()
{
    assertIsCurrent(queue());

    m_savepointsAreValid = false;

    String databaseCloseErrorMessage;
    if (isDatabaseOpen()) {
        if (m_connection->close() != SQLITE_OK) {
            RELEASE_LOG_ERROR(Extensions, "Failed to close storage database for extension %s", makeUTF8CString(m_uniqueIdentifier));
            databaseCloseErrorMessage = "Failed to close extension storage database."_s;
        }
        m_isDatabaseOpen = false;
    }

    if (m_useInMemoryDatabase)
        return databaseCloseErrorMessage;

    String deleteDatabaseFileErrorMessage = deleteDatabaseFileAtURL(databaseURL(), false);

    // An error from closing the database takes precedence over an error deleting the database file.
    return !databaseCloseErrorMessage.isEmpty() ? databaseCloseErrorMessage : deleteDatabaseFileErrorMessage;
}

String WebExtensionSQLiteStore::handleSchemaVersioning(bool deleteDatabaseFileOnError)
{
    SchemaVersion currentSchemaVersion = currentDatabaseSchemaVersion();
    SchemaVersion schemaVersion = migrateToCurrentSchemaVersionIfNeeded();

    if (schemaVersion != currentSchemaVersion) {
        RELEASE_LOG_ERROR(Extensions, "Schema version (%d) does not match the supported schema version (%d) in database for extension %s", schemaVersion, currentSchemaVersion, makeUTF8CString(m_uniqueIdentifier));

        if (!m_useInMemoryDatabase && deleteDatabaseFileOnError)
            return deleteDatabaseFileAtURL(databaseURL(), true);

        m_connection->close();

        m_isDatabaseOpen = false;

        return "Failed to open extension storage database because of an invalid schema version."_s;
    }

    return nullString();
}

SchemaVersion WebExtensionSQLiteStore::migrateToCurrentSchemaVersionIfNeeded()
{
    assertIsCurrent(queue());

    auto schemaVersion = databaseSchemaVersion();
    auto currentSchemaVersion = currentDatabaseSchemaVersion();
    if (schemaVersion == currentSchemaVersion)
        return schemaVersion;

    // The initial implementation of this class didn't store the schema version, which is indistinguishable from the database not existing at all.
    // Because of this, we still need to do the migration when schemaVersion is 0, even though this is unnecessary if the database we just created,
    // but we don't want to spam the log every time we create a new database.
    if (!!schemaVersion)
        RELEASE_LOG_INFO(Extensions, "Schema version (%d) does not match our supported schema version (%d) in database for extension %s, recreating database", schemaVersion, currentSchemaVersion, makeUTF8CString(m_uniqueIdentifier));

    // Someday we might migrate existing data from an older schema version, but we just start over for now.
    if (resetDatabaseSchema() != SQLITE_DONE)
        return 0;

    if (setDatabaseSchemaVersion(0) != SQLITE_DONE)
        return 0;

    vacuum();

    // We're dealing with a fresh database. Create the schema from scratch.
    if (createFreshDatabaseSchema() != SQLITE_DONE)
        return 0;

    setDatabaseSchemaVersion(currentDatabaseSchemaVersion());

    return currentDatabaseSchemaVersion();
}

void WebExtensionSQLiteStore::createSavepoint(CompletionHandler<void(Markable<WTF::UUID> savepointIdentifier, const String& errorMessage)>&& completionHandler)
{
    auto savepointIdentifier = UUID::createVersion4();

    m_queue->dispatch([protectedThis = Ref { *this }, savepointIdentifier = crossThreadCopy(savepointIdentifier), completionHandler = WTF::move(completionHandler)]() mutable {
        String errorMessage;
        if (!protectedThis->openDatabaseIfNecessary(errorMessage, false)) {
            WorkQueue::mainSingleton().dispatch([errorMessage = crossThreadCopy(errorMessage), completionHandler = WTF::move(completionHandler)]() mutable {
                completionHandler({ }, errorMessage);
            });

            return;
        }

        ASSERT(errorMessage.isEmpty());

        if (auto savepoint = protectedThis->beginSavepoint(); savepoint.id)
            protectedThis->m_savepoints.set(savepointIdentifier, savepoint);
        else
            errorMessage = "Failed to create savepoint."_s;

        protectedThis->m_savepointsAreValid = errorMessage.isEmpty();

        WorkQueue::mainSingleton().dispatch([errorMessage = crossThreadCopy(errorMessage), savepointIdentifier = crossThreadCopy(savepointIdentifier), completionHandler = WTF::move(completionHandler)]() mutable {
            completionHandler(errorMessage.isEmpty() ? std::optional(savepointIdentifier) : std::nullopt, errorMessage);
        });
    });
}

void WebExtensionSQLiteStore::commitSavepoint(WTF::UUID& savepointIdentifier, CompletionHandler<void(const String& errorMessage)>&& completionHandler)
{
    m_queue->dispatch([protectedThis = Ref { *this }, savepointIdentifier = crossThreadCopy(savepointIdentifier), completionHandler = WTF::move(completionHandler)]() mutable {
        String errorMessage;
        if (!protectedThis->m_savepointsAreValid) {
            WorkQueue::mainSingleton().dispatch([errorMessage = crossThreadCopy(errorMessage), completionHandler = WTF::move(completionHandler)]() mutable {
                completionHandler(errorMessage);
            });
            return;
        }

        if (!protectedThis->openDatabaseIfNecessary(errorMessage, false)) {
            WorkQueue::mainSingleton().dispatch([errorMessage = crossThreadCopy(errorMessage), completionHandler = WTF::move(completionHandler)]() mutable {
                completionHandler(errorMessage);
            });

            return;
        }

        ASSERT(errorMessage.isEmpty());

        auto savepoint = protectedThis->m_savepoints.find(savepointIdentifier);
        if (savepoint != protectedThis->m_savepoints.end() && protectedThis->releaseSavepoint(savepoint->value))
            protectedThis->m_savepoints.remove(savepoint);
        else
            errorMessage = "Failed to release savepoint."_s;

        WorkQueue::mainSingleton().dispatch([errorMessage = crossThreadCopy(errorMessage), completionHandler = WTF::move(completionHandler)]() mutable {
            completionHandler(errorMessage);
        });
    });
}

void WebExtensionSQLiteStore::rollbackToSavepoint(WTF::UUID& savepointIdentifier, CompletionHandler<void(const String& errorMessage)>&& completionHandler)
{
    m_queue->dispatch([protectedThis = Ref { *this }, savepointIdentifier = crossThreadCopy(savepointIdentifier), completionHandler = WTF::move(completionHandler)]() mutable {
        String errorMessage;
        if (!protectedThis->m_savepointsAreValid) {
            WorkQueue::mainSingleton().dispatch([errorMessage = crossThreadCopy(errorMessage), completionHandler = WTF::move(completionHandler)]() mutable {
                completionHandler(errorMessage);
            });
            return;
        }

        if (!protectedThis->openDatabaseIfNecessary(errorMessage, false)) {
            WorkQueue::mainSingleton().dispatch([errorMessage = crossThreadCopy(errorMessage), completionHandler = WTF::move(completionHandler)]() mutable {
                completionHandler(errorMessage);
            });

            return;
        }

        ASSERT(errorMessage.isEmpty());

        auto savepoint = protectedThis->m_savepoints.find(savepointIdentifier);
        if (savepoint != protectedThis->m_savepoints.end() && protectedThis->rollbackSavepoint(savepoint->value))
            protectedThis->m_savepoints.remove(savepoint);
        else
            errorMessage = "Failed to rollback to savepoint."_s;

        WorkQueue::mainSingleton().dispatch([errorMessage = crossThreadCopy(errorMessage), completionHandler = WTF::move(completionHandler)]() mutable {
            completionHandler(errorMessage);
        });
    });
}

} // namespace WebKit

#endif // ENABLE(WK_WEB_EXTENSIONS)
