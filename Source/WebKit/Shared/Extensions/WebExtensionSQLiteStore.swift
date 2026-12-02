// Copyright (C) 2024 Igalia, S.L. All rights reserved.
// Copyright (C) 2025 Apple Inc. All rights reserved.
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

#if canImport(SQLite3)
import SQLite3
#endif
@_spi(SQLite) internal import WebCore
import WebKit_Internal
import wtf

#if canImport(os)
import os
#endif

// Logs a failed SQLite call, with its query at private level.
func logSQLiteError(_ code: Int32, query: Swift.String? = nil) {
    if let query, !query.isEmpty {
        WebKit.LogChannel.Extensions().releaseLog
            .error("SQLite error (\(code)) occurred with query: \(query, privacy: .private)")
    } else {
        WebKit.LogChannel.Extensions().releaseLog.error("SQLite error (\(code)) occurred")
    }
}

extension SQLiteDatabase {
    func prepareLogged(_ sql: SQLText) throws(SQLiteError) -> SQLiteStatement {
        do throws(SQLiteError) {
            return try prepare(sql)
        } catch {
            logSQLiteError(error.code, query: sql.description)
            throw error
        }
    }

    func executeLogged(_ sql: SQLText) throws(SQLiteError) {
        do throws(SQLiteError) {
            try execute(sql)
        } catch {
            logSQLiteError(error.code, query: sql.description)
            throw error
        }
    }
}

// These log a failure with the statement's SQL and the values bound to it.
extension SQLiteStatement {
    mutating func stepLogged() throws(SQLiteError) -> Bool {
        do throws(SQLiteError) {
            return try step()
        } catch {
            logSQLiteError(error.code, query: expandedSQL)
            throw error
        }
    }

    mutating func executeLogged() throws(SQLiteError) {
        do throws(SQLiteError) {
            try execute()
        } catch {
            logSQLiteError(error.code, query: expandedSQL)
            throw error
        }
    }

    mutating func onlyRowLogged<Value>(_ body: (borrowing SQLiteRow) -> Value) throws(SQLiteError) -> Value? {
        do throws(SQLiteError) {
            return try onlyRow(body)
        } catch {
            logSQLiteError(error.code, query: expandedSQL)
            throw error
        }
    }
}

extension WebKit.WebExtensionSQLiteStore {
    private var database: SQLiteDatabase { SQLiteDatabase(connection()) }

    private var identifierForLogging: Swift.String { m_uniqueIdentifier.description }

    private func logWALFailure(_ errorString: Swift.String) {
        WebKit.LogChannel.Extensions().releaseLog
            .error("Failed to enable write-ahead logging on database for extension \(self.identifierForLogging): \(errorString)")
    }

    @cxx
    @implementation
    func openSQLiteDatabase(_ path: WTF.String, _ createIfNecessary: Bool) -> Int32 {
        do {
            try database.open(
                path: path.description,
                mode: createIfNecessary ? .readWriteCreate : .readWrite,
                options: [.fileProtectionCompleteUntilFirstUserAuthentication]
            )
            return SQLITE_OK
        } catch {
            return error.code
        }
    }

    @cxx
    @implementation
    func enableWAL() -> Bool {
        do {
            // SQLite docs: The synchronous NORMAL setting is a good choice for most applications running in WAL mode.
            try database.executeLogged("PRAGMA synchronous = NORMAL")
        } catch {
            logWALFailure(error.errorString)
            return false
        }

        do {
            var statement = try database.prepareLogged("PRAGMA journal_mode = WAL")
            guard try statement.stepLogged() else {
                logWALFailure(WebCore.SQLiteConnection.errorString(SQLITE_DONE).description)
                return false
            }
            guard try !statement.stepLogged() else {
                logWALFailure(WebCore.SQLiteConnection.errorString(SQLITE_ROW).description)
                return false
            }
        } catch {
            logWALFailure(error.errorString)
            return false
        }
        return true
    }

    // Binds keys to the placeholders; past SQLite's variable limit, runs overflow with them as one JSON array.
    func executeDelete(_ sql: SQLText, overflow: SQLText? = nil, binding keys: [WTF.String] = []) -> Bool {
        do {
            var statement: SQLiteStatement
            do {
                statement = try database.prepare(sql)
            } catch {
                guard let overflow, error.code == SQLITE_ERROR else {
                    logSQLiteError(error.code, query: sql.description)
                    throw error
                }
                statement = try database.prepareLogged(overflow)
                try statement.bind(jsonArray: keys, at: 1)
                try statement.executeLogged()
                return true
            }
            var position: Int32 = 1
            for key in keys {
                try statement.bind(text: key, at: position)
                // The statement prepared, so there are no more keys than SQLite's variable limit, an Int32.
                position &+= 1
            }
            try statement.executeLogged()
            return true
        } catch {
            return false
        }
    }

    // The keys, or nil when a key holds a NUL, which the query cannot match.
    func keysForQuery(_ keys: WebKit.WebExtensionStringVector) -> [WTF.String]? {
        var strings: [WTF.String] = []
        strings.reserveCapacity(keys.size())
        for index in 0..<keys.size() {
            let key = keys[index]
            if key.contains(CChar16(0)) {
                return nil
            }
            strings.append(key)
        }
        return strings
    }

    func isTableEmpty(_ table: SQLText) -> Bool {
        // A query that fails to prepare reads as empty.
        guard var statement = try? database.prepareLogged("SELECT COUNT(*) FROM \(table)") else {
            assertionFailure()
            return true
        }
        // A step error reads as empty.
        guard let count = try? statement.firstRow({ $0.int64(0) }) else {
            return true
        }
        return count == 0
    }

    @cxx
    @implementation
    func vacuum() {
        do {
            try database.executeLogged("VACUUM")
        } catch {
            WebKit.LogChannel.Extensions().releaseLog
                .error("Failed to vacuum database for extension \(self.identifierForLogging): \(error.message) (\(error.code))")
        }
    }

    @cxx
    @implementation
    func databaseSchemaVersion() -> Int32 {
        database.userVersion
    }

    @cxx
    @implementation
    func setDatabaseSchemaVersion(_ newVersion: Int32) -> Int32 {
        do {
            try database.setUserVersion(newVersion)
            return SQLITE_DONE
        } catch {
            logSQLiteError(error.code, query: "PRAGMA user_version = \(newVersion)")
            WebKit.LogChannel.Extensions().releaseLog
                .error(
                    "Failed to set database version for extension \(self.identifierForLogging): \(error.message) (\(error.code))"
                )
            return error.code
        }
    }

    @cxx
    @implementation
    func beginSavepoint() -> WebCore.SQLiteTransactionHandle {
        let savepoint = database.beginKeptSavepoint()
        if savepoint.id == 0 {
            logSQLiteError(self.database.lastErrorCode & 0xff)
            WebKit.LogChannel.Extensions().releaseLog
                .error(
                    "Failed to create storage savepoint for extension \(self.identifierForLogging). \(self.database.lastErrorMessage) (\(self.database.lastErrorCode & 0xff))"
                )
        }
        return savepoint
    }

    @cxx
    @implementation
    func releaseSavepoint(_ savepoint: WebCore.SQLiteTransactionHandle) -> Bool {
        do {
            try database.releaseKeptSavepoint(savepoint)
            return true
        } catch {
            logSQLiteError(error.code)
            WebKit.LogChannel.Extensions().releaseLog
                .error(
                    "Failed to release storage savepoint for extension \(self.identifierForLogging). \(error.message) (\(error.code))"
                )
            return false
        }
    }

    @cxx
    @implementation
    func rollbackSavepoint(_ savepoint: WebCore.SQLiteTransactionHandle) -> Bool {
        do {
            try database.rollbackKeptSavepoint(savepoint)
            return true
        } catch {
            logSQLiteError(error.code)
            WebKit.LogChannel.Extensions().releaseLog
                .error(
                    "Failed to rollback to storage savepoint for extension \(self.identifierForLogging). \(error.message) (\(error.code))"
                )
            return false
        }
    }
}
