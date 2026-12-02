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

#pragma once

#include <WebCore/SQLiteConnection.h>
#include <wtf/CompletionHandler.h>
#include <wtf/Forward.h>
#include <wtf/Function.h>
#include <wtf/HashMap.h>
#include <wtf/Markable.h>
#include <wtf/Noncopyable.h>
#include <wtf/SwiftBridging.h>
#include <wtf/URL.h>
#include <wtf/UUID.h>
#include <wtf/WeakPtr.h>
#include <wtf/WorkQueue.h>
#include <wtf/text/WTFString.h>

namespace API {
class Error;
}

namespace WebKit {

typedef int SchemaVersion;
typedef int DatabaseResult;
using WTF::UUID;

// FIXME: (rdar://170854276) Swift cannot spell a class template specialization; this alias goes when it can.
using WebExtensionStringVector = Vector<String>;

class SWIFT_PRIVATE_FILEID("WebKit/WebExtensionSQLiteStore.swift") WebExtensionSQLiteStore : public ThreadSafeRefCountedAndCanMakeThreadSafeWeakPtr<WebExtensionSQLiteStore> {
    WTF_MAKE_TZONE_ALLOCATED(WebExtensionSQLiteStore);
    WTF_MAKE_NONCOPYABLE(WebExtensionSQLiteStore)

public:
    WebExtensionSQLiteStore(const String& uniqueIdentifier, const String& directory, bool useInMemoryDatabase);
    virtual ~WebExtensionSQLiteStore() { close(); };

    bool useInMemoryDatabase() { return m_useInMemoryDatabase; };

    SWIFT_UNAVAILABLE_IN_SWIFT void close();
    void deleteDatabase(CompletionHandler<void(const String& errorMessage)>&&);

    void createSavepoint(CompletionHandler<void(Markable<WTF::UUID> savepointIdentifier, const String& errorMessage)>&&);
    void commitSavepoint(WTF::UUID& savepointIdentifier, CompletionHandler<void(const String& errorMessage)>&&);
    void rollbackToSavepoint(WTF::UUID& savepointIdentifier, CompletionHandler<void(const String& errorMessage)>&&);

protected:
    SchemaVersion databaseSchemaVersion();
    bool openDatabaseIfNecessary(String& outErrorMessage, bool createIfNecessary);
    String deleteDatabaseIfEmpty();

    virtual DatabaseResult createFreshDatabaseSchema() = 0;
    virtual DatabaseResult resetDatabaseSchema() = 0;
    virtual bool isDatabaseEmpty() = 0;
    virtual SchemaVersion currentDatabaseSchemaVersion() = 0;
    virtual URL databaseURL() = 0;

    DatabaseResult setDatabaseSchemaVersion(SchemaVersion newVersion);
    virtual SchemaVersion migrateToCurrentSchemaVersionIfNeeded();

    WorkQueue& queue() LIFETIME_BOUND { return m_queue; };
    String uniqueIdentifier() { return m_uniqueIdentifier; };
    URL directory() { return m_directory; };

    static URL inMemoryDatabaseURL();
    WebCore::SQLiteConnection& connection() const { return m_connection.get(); }

private:
    void vacuum();
    NODELETE bool isDatabaseOpen();
    String openDatabase(const URL& databaseURL, bool createIfNecessary, bool deleteDatabaseFileOnError);
    SWIFT_UNAVAILABLE_IN_SWIFT bool openConnection(const URL& databaseURL, bool createIfNecessary, RefPtr<API::Error>&);
    int openSQLiteDatabase(String path, bool createIfNecessary);
    bool enableWAL();
    String deleteDatabaseFileAtURL(const URL& databaseURL, bool reopenDatabase);
    String deleteDatabase();

    WebCore::SQLiteTransactionHandle beginSavepoint();
    bool releaseSavepoint(WebCore::SQLiteTransactionHandle);
    bool rollbackSavepoint(WebCore::SQLiteTransactionHandle);

    String handleSchemaVersioning(bool deleteDatabaseFileOnError);

    String m_uniqueIdentifier;
    URL m_directory;
    SWIFT_UNAVAILABLE_IN_SWIFT const Ref<WebCore::SQLiteConnection> m_connection;
    bool m_isDatabaseOpen { false };
    const Ref<WorkQueue> m_queue;
    bool m_useInMemoryDatabase;
    bool m_savepointsAreValid { true };
    SWIFT_UNAVAILABLE_IN_SWIFT HashMap<WTF::UUID, WebCore::SQLiteTransactionHandle> m_savepoints;
};

} // namespace WebKit
