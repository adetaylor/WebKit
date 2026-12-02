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

extension WebKit.WebExtensionDeclarativeNetRequestSQLiteStore {
    private var database: SQLiteDatabase { SQLiteDatabase(rulesConnection()) }

    private var table: SQLText {
        switch m_storageType {
        case .Dynamic:
            "dynamic_rules"
        default:
            "session_rules"
        }
    }

    private var tableForLogging: Swift.String {
        switch m_storageType {
        case .Dynamic:
            "dynamic_rules"
        default:
            "session_rules"
        }
    }

    private static func values(_ ruleIDs: borrowing WebKit.DeclarativeNetRequestRuleIDVector) -> [Double] {
        var values: [Double] = []
        values.reserveCapacity(ruleIDs.size())
        for index in 0..<ruleIDs.size() {
            values.append(ruleIDs[index])
        }
        return values
    }

    @cxx
    @implementation
    override func createFreshDatabaseSchema() -> Int32 {
        do {
            try database.executeLogged("CREATE TABLE \(table) (id INTEGER PRIMARY KEY NOT NULL, rule BLOB NOT NULL)")
            return SQLITE_DONE
        } catch {
            WebKit.LogChannel.Extensions().releaseLog
                .error(
                    "Failed to create \(self.tableForLogging) database for extension \(self.identifierForLogging().description): \(error.message) (\(error.code))"
                )
            return error.code
        }
    }

    @cxx
    @implementation
    override func resetDatabaseSchema() -> Int32 {
        do {
            try database.executeLogged("DROP TABLE IF EXISTS \(table)")
            return SQLITE_DONE
        } catch {
            WebKit.LogChannel.Extensions().releaseLog
                .error(
                    "Failed to reset \(self.tableForLogging) database schema for extension \(self.identifierForLogging().description): \(error.message) (\(error.code))"
                )
            return error.code
        }
    }

    @cxx
    @implementation
    override func isDatabaseEmpty() -> Bool {
        isTableEmpty(table)
    }

    // A failed prepare or step ends the list with no error.
    @cxx
    @implementation
    func selectExistingRuleIDs(_ ruleIDs: WebKit.DeclarativeNetRequestRuleIDVector) -> WebKit.DeclarativeNetRequestRuleIDVector {
        var existing = WebKit.DeclarativeNetRequestRuleIDVector()
        do {
            var statement = try database.prepareLogged("SELECT id FROM \(table) WHERE id in (\(numbers: Self.values(ruleIDs)))")
            try statement.forEachRow { row in
                existing.append(consuming: Double(row.int64(0)))
            }
        } catch {}
        return existing
    }

    @cxx
    @implementation
    func deleteRuleRows(_ ruleIDs: WebKit.DeclarativeNetRequestRuleIDVector) -> Bool {
        executeDelete("DELETE FROM \(table) WHERE id IN (\(numbers: Self.values(ruleIDs)))")
    }

    // A failed bind leaves its parameter NULL and the statement runs.
    @cxx
    @implementation
    func selectRuleRows(_ ruleIDs: WebKit.DeclarativeNetRequestRuleIDVector) -> WebKit.DeclarativeNetRequestOptionalRuleRows {
        var rows = WebKit.DeclarativeNetRequestRuleRows()
        let count = ruleIDs.size()
        do {
            var statement: SQLiteStatement
            if count > 0 {
                do {
                    statement = try database.prepareLogged("SELECT * FROM \(table) WHERE id IN (\(placeholders: count))")
                } catch {
                    return nil
                }
                var position: Int32 = 1
                for index in 0..<count {
                    try? statement.bind(ruleIDs[index], at: position)
                    // The statement prepared, so there are no more IDs than SQLite's variable limit, an Int32.
                    position &+= 1
                }
            } else {
                statement = try database.prepareLogged("SELECT * FROM \(table)")
            }
            try statement.forEachRow { row in
                row.withBlob(1) { bytes in
                    if !bytes.isEmpty {
                        WebKit.appendDeclarativeNetRequestRule(&rows, bytes)
                    }
                }
            }
        } catch {}
        return WebKit.DeclarativeNetRequestOptionalRuleRows(consume rows)
    }

    @cxx
    @implementation
    func insertRuleRow(_ ruleID: Double, _ rule: WTF.String) -> Bool {
        do {
            var statement = try database.prepareLogged("INSERT INTO \(table) (id, rule) VALUES (?, ?)")
            try statement.bind(ruleID, at: 1)
            try statement.bind(text: rule, at: 2)
            try statement.executeLogged()
            return true
        } catch {
            return false
        }
    }

    @cxx
    @implementation
    func legacyRuleRows() -> WebKit.DeclarativeNetRequestLegacyRowVector {
        var rows = WebKit.DeclarativeNetRequestLegacyRowVector()
        do {
            var statement = try database.prepareLogged("SELECT * FROM \(table)")
            try statement.forEachRow { row in
                let ruleID = row.text(0)
                row.withBlob(1) { bytes in
                    WebKit.appendDeclarativeNetRequestLegacyRow(&rows, ruleID, bytes)
                }
            }
        } catch {}
        return rows
    }

    @cxx
    @implementation
    func updateLegacyRuleRow(_ ruleID: WTF.String, _ rule: WTF.String) -> Bool {
        do {
            var statement = try database.prepareLogged("UPDATE \(table) SET rule = ? WHERE id = ?")
            try statement.bind(text: rule, at: 1)
            try statement.bind(text: ruleID, at: 2)
            try statement.executeLogged()
            return true
        } catch {
            return false
        }
    }
}
