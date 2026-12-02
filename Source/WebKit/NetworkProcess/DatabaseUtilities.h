/*
 * Copyright (C) 2021 Apple Inc. All rights reserved.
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
#include <WebCore/SQLiteDatabase.h>
#include <WebCore/SQLiteTransaction.h>
#include <wtf/RobinHoodHashMap.h>
#include <wtf/Scope.h>
#include <wtf/SwiftBridging.h>
#include <wtf/WorkQueue.h>

namespace WebCore {
class PrivateClickMeasurement;
class SQLiteStatement;
class SQLiteStatementAutoResetScope;
}

namespace WebKit {

enum class PrivateClickMeasurementAttributionType : bool;

using TableAndIndexPair = std::pair<String, std::optional<String>>;
// FIXME: (rdar://170854276) Swift cannot spell a class template specialization; this alias goes when it can.
using DatabaseUtilitiesStringVector = Vector<String>;

struct DatabaseUtilitiesOpenResult {
    bool createdNewFile { false };
    bool opened { false };
};

class DatabaseUtilities {
protected:
    DatabaseUtilities(WorkQueue&, String&& storageFilePath);
    // For a database used on a thread that is not a WorkQueue's, such as the statistics actor's (Swift's default
    // executor): there is no queue to assert on, and what is asserted is that it is not the main thread.
    explicit DatabaseUtilities(String&& storageFilePath);
    ~DatabaseUtilities();

    SWIFT_UNAVAILABLE_IN_SWIFT WebCore::SQLiteStatementAutoResetScope scopedStatement(std::unique_ptr<WebCore::SQLiteStatement>&, ASCIILiteral query, ASCIILiteral logString) const;
    [[nodiscard]] ScopeExit<Function<void()>> beginTransactionIfNecessary();
    enum class CreatedNewFile : bool { No, Yes };
    CreatedNewFile openDatabaseAndCreateSchemaIfNecessary();
    void enableForeignKeys();
    void close();
    void interrupt();
    virtual bool createSchema() = 0;
    virtual bool createUniqueIndices() = 0;
    virtual void destroyStatements() = 0;
    virtual String getDomainStringFromDomainID(unsigned) const = 0;
    virtual bool needsUpdatedSchema() = 0;
    virtual const MemoryCompactLookupOnlyRobinHoodHashMap<String, TableAndIndexPair>& expectedTableAndIndexQueries() LIFETIME_BOUND = 0;
    virtual std::span<const ASCIILiteral> sortedTables() = 0;
    TableAndIndexPair currentTableAndIndexQueries(const String&);
    String stripIndexQueryToMatchStoredValue(ASCIILiteral originalQuery);
    void migrateDataToNewTablesIfNecessary();
    Vector<String> columnsForTable(ASCIILiteral tableName);
    bool addMissingColumnToTable(ASCIILiteral tableName, ASCIILiteral columnName);

    WebCore::PrivateClickMeasurement buildPrivateClickMeasurementFromDatabase(WebCore::SQLiteStatement&, PrivateClickMeasurementAttributionType) const;

    const String m_storageFilePath;
    SWIFT_UNAVAILABLE_IN_SWIFT const Ref<WebCore::SQLiteConnection> m_connection;
    SWIFT_UNAVAILABLE_IN_SWIFT const CheckedRef<WebCore::SQLiteDatabase> m_database;
    SWIFT_UNAVAILABLE_IN_SWIFT mutable WebCore::SQLiteTransaction m_transaction;
    // Null for the database made without a queue.
    const RefPtr<WorkQueue> m_queue;

    void assertIsOnDatabaseThread() const;
    void releaseAssertIsOnDatabaseThread() const;
};

// FIXME: (rdar://186220315) A class with a protected destructor that can be neither copied nor moved does not import, so
// Swift cannot name DatabaseUtilities; this class and DatabaseUtilities' forwarders to it go when it can.
class SWIFT_PRIVATE_FILEID("WebKit/DatabaseUtilities.swift") DatabaseUtilitiesStatements {
public:
    DatabaseUtilitiesStatements() = delete;

private:
    friend class DatabaseUtilities;

    // address: the DatabaseUtilities whose %p each log line starts with.
    static DatabaseUtilitiesOpenResult openDatabase(WebCore::SQLiteConnection&, uintptr_t address, String path);
    static void enableForeignKeys(WebCore::SQLiteConnection&, uintptr_t address);
    static void close(WebCore::SQLiteConnection&);
    static void interrupt(WebCore::SQLiteConnection&);
    static String stripIndexQueryToMatchStoredValue(String query);
    static TableAndIndexPair currentTableAndIndexQueries(WebCore::SQLiteConnection&, uintptr_t address, String tableName);
    static bool renameTable(WebCore::SQLiteConnection&, String table);
    static bool copyTable(WebCore::SQLiteConnection&, String table);
    static bool dropTable(WebCore::SQLiteConnection&, String table);
    static DatabaseUtilitiesStringVector columnsForTable(WebCore::SQLiteConnection&, uintptr_t address, String tableName);
    static bool addMissingColumnToTable(WebCore::SQLiteConnection&, uintptr_t address, String tableName, String columnName);
};

} // namespace WebKit
