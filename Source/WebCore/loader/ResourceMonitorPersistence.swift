// Copyright (C) 2025 Apple Inc. All rights reserved.
// Copyright (C) 2026 Apple Inc. All rights reserved.
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions
// are met:
// 1. Redistributions of source code must retain the above copyright
//    notice, this list of conditions and the following disclaimer.
// 2. Redistributions in binary form must reproduce the above copyright
//    notice, this list of conditions and the following disclaimer in the
//    documentation and/or other materials provided with the distribution.
//
// THIS SOFTWARE IS PROVIDED BY APPLE INC. AND ITS CONTRIBUTORS ``AS IS''
// AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
// THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL APPLE INC. OR ITS CONTRIBUTORS
// BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
// CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
// SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
// INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
// CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
// ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF
// THE POSSIBILITY OF SUCH DAMAGE.

internal import WebCore_Private.Core.ResourceMonitorPersistence
internal import WebCore_Private.Core.SQLiteDatabase
internal import WebCore_Private.Core.SQLiteStatement
#if canImport(os)
internal import os
#endif

extension WebCore.ResourceMonitorPersistence {
    /// Opens or creates the database in `directoryPath`, in memory if it is empty, with its table and indexes, and
    /// prepares the insert statement; on a failure, logs it, closes the database and returns false.
    @cxx
    @implementation
    func openDatabase(_ directoryPath: WTF.String) -> Bool {
        let opened = createDatabase(directoryPath)
        guard opened, let database = database() else {
            return failToOpen("open database")
        }

        if !database.tableExistsForString(sqliteIDBString("records")) {
            if !database.executeCommandForString(sqliteIDBString("CREATE TABLE records (host TEXT NOT NULL, access REAL NOT NULL)")) {
                return failToOpen("create `record` table")
            }
            resourceMonitoringLogger.log("ResourceMonitorPersistence::openDatabase: Table \("records", privacy: .public) created")
        }

        if !database.indexExistsForString(sqliteIDBString("idx_records_host")) {
            if !database.executeCommandForString(sqliteIDBString("CREATE INDEX idx_records_host ON records(host)")) {
                return failToOpen("create `host` index on `record` table")
            }
            resourceMonitoringLogger.log("ResourceMonitorPersistence::openDatabase: Index \("idx_records_host", privacy: .public) created")
        }

        if !database.indexExistsForString(sqliteIDBString("idx_records_access")) {
            if !database.executeCommandForString(sqliteIDBString("CREATE INDEX idx_records_access ON records(access)")) {
                return failToOpen("create `access` index on `record` table")
            }
            resourceMonitoringLogger.log(
                "ResourceMonitorPersistence::openDatabase: Index \("idx_records_access", privacy: .public) created"
            )
        }

        if !prepareInsertStatement() {
            return failToOpen("prepare insert statement")
        }

        database.turnOnIncrementalAutoVacuum()
        return true
    }

    /// Deletes every record.
    @cxx
    @implementation
    func deleteAllRecords() {
        let owner = database()?.prepareStatementForString(sqliteIDBString("DELETE FROM records"))
        guard let statement = owner?.get(), statement.executeCommand() else {
            reportSQLError("deleteAllRecords", "delete all records")
            return
        }
        resourceMonitoringLogger.log("ResourceMonitorPersistence::deleteAllRecords: Deleted all records")
    }

    /// Deletes the records of accesses older than `expirationDuration` before `now`.
    @cxx
    @implementation
    func deleteExpiredRecords(_ now: Double, _ expirationDuration: Double) {
        let expirationTime = Self.wallTimeFromContinuousTime(now - expirationDuration)

        let owner = database()?.prepareStatementForString(sqliteIDBString("DELETE FROM records WHERE access < ?"))
        guard let statement = owner?.get(), statement.bindDouble(1, expirationTime) == sqliteIDBResultOK, statement.executeCommand()
        else {
            reportSQLError("deleteExpiredRecords", "delete expired records")
            return
        }
        resourceMonitoringLogger.log("ResourceMonitorPersistence::deleteExpiredRecords: Deleted expired records")
    }

    /// Records an access to `host` at `time`, if the database is open.
    @cxx
    @implementation
    func recordAccess(_ host: WTF.String, _ time: Double) {
        guard let statement = insertStatement() else {
            return
        }
        _ = statement.reset()

        let access = Self.wallTimeFromContinuousTime(time)
        if statement.bindString(1, host) != sqliteIDBResultOK
            || statement.bindDouble(2, access) != sqliteIDBResultOK
            || !statement.executeCommand()
        {
            let (code, message) = lastError()
            resourceMonitoringLogger.log(
                "ResourceMonitorPersistence::recordAccess: Failed to insert record (\(code)) - \(message, privacy: .public)"
            )
        }
    }

    /// Every record, oldest first; none if the records cannot be read.
    ///
    /// Each time is `ContinuousApproximateTime`'s seconds since its epoch.
    func importRecords() -> [(host: WTF.String, time: Double)] {
        let owner = database()?.prepareStatementForString(sqliteIDBString("SELECT host,access FROM records ORDER BY access"))
        guard let statement = owner?.get() else {
            reportSQLError("importRecords", "fetch records of host and access")
            return []
        }

        var records: [(host: WTF.String, time: Double)] = []
        while statement.step() == sqliteIDBResultRow {
            let host = statement.columnText(0)
            let access = statement.columnDouble(1)
            records.append((host, Self.continuousTimeFromWallTime(access)))
        }
        return records
    }

    private func failToOpen(_ action: Swift.String) -> Bool {
        reportSQLError("openDatabase", action)
        closeDatabase()
        return false
    }

    private func lastError() -> (Int32, Swift.String) {
        guard let database = database() else {
            return (0, "")
        }
        return (database.lastError(), resourceMonitorLogString(database.lastErrorMessage()))
    }

    private func reportSQLError(_ method: Swift.String, _ action: Swift.String) {
        let (code, message) = lastError()
        resourceMonitoringLogger.error(
            "ResourceMonitorPersistence::\(method, privacy: .public): Failed to \(action, privacy: .public) (\(code)) - \(message, privacy: .public)"
        )
    }
}
