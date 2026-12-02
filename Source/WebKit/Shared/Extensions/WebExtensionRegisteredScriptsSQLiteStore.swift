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

extension WebKit.WebExtensionRegisteredScriptsSQLiteStore {
    private var database: SQLiteDatabase { SQLiteDatabase(scriptsConnection()) }

    @cxx
    @implementation
    override func createFreshDatabaseSchema() -> Int32 {
        do {
            try database.executeLogged("CREATE TABLE registered_scripts (key TEXT PRIMARY KEY NOT NULL, script BLOB NOT NULL)")
            return SQLITE_DONE
        } catch {
            WebKit.LogChannel.Extensions().releaseLog
                .error(
                    "Failed to create registered_scripts database for extension \(self.identifierForLogging().description): \(error.message) (\(error.code))"
                )
            return error.code
        }
    }

    @cxx
    @implementation
    override func resetDatabaseSchema() -> Int32 {
        do {
            try database.executeLogged("DROP TABLE IF EXISTS registered_scripts")
            return SQLITE_DONE
        } catch {
            WebKit.LogChannel.Extensions().releaseLog
                .error(
                    "Failed to reset registered_scripts database schema for extension \(self.identifierForLogging().description): \(error.message) (\(error.code))"
                )
            return error.code
        }
    }

    @cxx
    @implementation
    override func isDatabaseEmpty() -> Bool {
        isTableEmpty("registered_scripts")
    }

    @cxx
    @implementation
    func deleteScriptRows(_ ids: WebKit.WebExtensionStringVector) -> Bool {
        guard let keys = keysForQuery(ids) else {
            return false
        }
        return executeDelete(
            "DELETE FROM registered_scripts WHERE key IN (\(placeholders: keys.count))",
            overflow: "DELETE FROM registered_scripts WHERE key IN (SELECT value FROM json_each(?))",
            binding: keys
        )
    }

    @cxx
    @implementation
    func insertScriptRow(_ key: WTF.String, _ script: WTF.String) -> Bool {
        do {
            var statement = try database.prepareLogged("INSERT INTO registered_scripts (key, script) VALUES (?, ?)")
            try statement.bind(text: key, at: 1)
            try statement.bind(text: script, at: 2)
            try statement.executeLogged()
            return true
        } catch {
            return false
        }
    }

    @cxx
    @implementation
    func scriptRows() -> WebKit.WebExtensionStringVector {
        var scripts = WebKit.WebExtensionStringVector()
        do {
            var statement = try database.prepareLogged("SELECT * FROM registered_scripts")
            try statement.forEachRow { row in
                scripts.append(consuming: row.text(1))
            }
        } catch {}
        return scripts
    }

    @cxx
    @implementation
    func legacyScriptRows() -> WebKit.RegisteredScriptsLegacyRowVector {
        var rows = WebKit.RegisteredScriptsLegacyRowVector()
        do {
            var statement = try database.prepareLogged("SELECT * FROM registered_scripts")
            try statement.forEachRow { row in
                let key = row.text(0)
                row.withBlob(1) { bytes in
                    WebKit.appendRegisteredScriptsLegacyRow(&rows, key, bytes)
                }
            }
        } catch {}
        return rows
    }

    @cxx
    @implementation
    func updateScriptRow(_ key: WTF.String, _ script: WTF.String) -> Bool {
        do {
            var statement = try database.prepareLogged("UPDATE registered_scripts SET script = ? WHERE key = ?")
            try statement.bind(text: script, at: 1)
            try statement.bind(text: key, at: 2)
            try statement.executeLogged()
            return true
        } catch {
            return false
        }
    }
}
