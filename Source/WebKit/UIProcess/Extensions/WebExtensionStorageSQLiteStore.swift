// Copyright (C) 2025 Igalia, S.L. All rights reserved.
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

extension WebKit.WebExtensionStorageSQLiteStore {
    private var database: SQLiteDatabase { SQLiteDatabase(storageConnection()) }

    // A NULL column reads as the empty String.
    @inline(always)
    private static func nullToEmpty(_ row: borrowing SQLiteRow, _ column: Int32, _ text: inout WTF.String) {
        if text.isNull() && row.isNull(column) {
            text = Self.emptyStorageString()
        }
    }

    @cxx
    @implementation
    override func createFreshDatabaseSchema() -> Int32 {
        do {
            try database.executeLogged("CREATE TABLE extension_storage (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL)")
            return SQLITE_DONE
        } catch {
            WebKit.LogChannel.Extensions().releaseLog
                .error(
                    "Failed to create the extension_storage table for extension \(self.identifierForLogging().description): \(error.message) (\(error.code))"
                )
            return error.code
        }
    }

    @cxx
    @implementation
    override func resetDatabaseSchema() -> Int32 {
        do {
            try database.executeLogged("DROP TABLE IF EXISTS extension_storage")
            return SQLITE_DONE
        } catch {
            WebKit.LogChannel.Extensions().releaseLog
                .error(
                    "Failed to reset database schema for extension \(self.identifierForLogging().description): \(error.message) (\(error.code))"
                )
            return error.code
        }
    }

    @cxx
    @implementation
    override func isDatabaseEmpty() -> Bool {
        isTableEmpty("extension_storage")
    }

    // In the functions that read rows with forEachRow: a row that fails to step ends the result with no error,
    // and a key or value that is not valid UTF-8 reads as a null String.
    @cxx
    @implementation
    func selectAllKeys() -> WebKit.WebExtensionStringVector {
        var keys = WebKit.WebExtensionStringVector()
        do {
            var statement = try database.prepareLogged("SELECT key FROM extension_storage")
            try statement.forEachRow { row in
                var key = row.text(0)
                Self.nullToEmpty(row, 0, &key)
                Self.appendString(&keys, &key)
            }
        } catch {}
        return keys
    }

    @cxx
    @implementation
    func selectAllKeysAndValues() -> WebKit.StorageKeyedData {
        var results = WebKit.StorageKeyedData()
        do {
            var statement = try database.prepareLogged("SELECT * FROM extension_storage")
            try statement.forEachRow { row in
                var key = row.text(0)
                Self.nullToEmpty(row, 0, &key)
                var value = row.text(1)
                Self.nullToEmpty(row, 1, &value)
                Self.addKeyedValue(&results, &key, &value)
            }
        } catch {}
        return results
    }

    @cxx
    @implementation
    func selectKeysAndValues(_ keys: WebKit.WebExtensionStringVector) -> WebKit.StorageKeyedData {
        var results = WebKit.StorageKeyedData()
        guard let strings = keysForQuery(keys) else {
            return results
        }
        do {
            var statement = try database.prepareLogged("SELECT * FROM extension_storage WHERE key IN (SELECT value FROM json_each(?))")
            try statement.bind(jsonArray: strings, at: 1)
            try statement.forEachRow { row in
                var key = row.text(0)
                Self.nullToEmpty(row, 0, &key)
                var value = row.text(1)
                Self.nullToEmpty(row, 1, &value)
                Self.addKeyedValue(&results, &key, &value)
            }
        } catch {}
        return results
    }

    @cxx
    @implementation
    func selectStorageSize() -> WebKit.StorageSizeResult {
        var result = WebKit.StorageSizeResult()
        do {
            var statement = try database.prepareLogged("SELECT SUM(LENGTH(key) + LENGTH(value)) FROM extension_storage")
            let size = try statement.onlyRowLogged { row in row.int64(0) }
            if let size {
                result.size = size
            } else {
                result.errorCode = .init(SQLITE_DONE)
            }
        } catch {
            result.errorCode = .init(error.code)
        }
        return result
    }

    @cxx
    @implementation
    func insertOrReplaceRow(_ key: WTF.String, _ value: WTF.String) -> Bool {
        do {
            var statement = try database.prepareLogged("INSERT OR REPLACE INTO extension_storage (key, value) VALUES (?, ?)")
            try statement.bind(text: key, at: 1)
            try statement.bind(text: value, at: 2)
            try statement.executeLogged()
            return true
        } catch {
            return false
        }
    }

    @cxx
    @implementation
    func deleteRows(_ keys: WebKit.WebExtensionStringVector) -> Bool {
        guard let strings = keysForQuery(keys) else {
            return false
        }
        return executeDelete(
            "DELETE FROM extension_storage WHERE key IN (\(placeholders: strings.count))",
            overflow: "DELETE FROM extension_storage WHERE key IN (SELECT value FROM json_each(?))",
            binding: strings
        )
    }
}
