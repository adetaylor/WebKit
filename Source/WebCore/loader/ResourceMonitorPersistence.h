/*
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

#include "SQLiteDatabase.h"
#include <wtf/SwiftBridging.h>
#include <wtf/ThreadAssertions.h>
#include <wtf/ThreadSafeRefCounted.h>
#include <wtf/text/WTFString.h>

namespace WebCore {

class SQLiteStatement;

// The members not defined inline are in ResourceMonitorPersistence.swift, except the database's creation and
// destruction, which live in std::unique_ptr members Swift cannot fill or reset, and the time conversions, which call
// a function template. It is used, and last released, only on ResourceMonitorThrottlerHolder's shared work queue, held
// there by the throttler's Swift state. Swift holds it only by strong references, counted by ref() and deref(), which
// are atomic.
class SWIFT_PRIVATE_FILEID("WebCore/ResourceMonitorPersistence.swift") ResourceMonitorPersistence final : public ThreadSafeRefCounted<ResourceMonitorPersistence> {
public:
    static Ref<ResourceMonitorPersistence> create() { return adoptRef(*new ResourceMonitorPersistence); }
    WEBCORE_EXPORT ~ResourceMonitorPersistence();

    bool openDatabase(String directoryPath);

    void deleteAllRecords();
    // The times are ContinuousApproximateTime's seconds since its epoch.
    void deleteExpiredRecords(double now, double expirationDuration);
    void recordAccess(String host, double time);

private:
    ResourceMonitorPersistence();

    bool createDatabase(const String& directoryPath);
    bool prepareInsertStatement();
    void closeDatabase();
    SQLiteDatabase* database() const { return m_sqliteDB.get(); }
    SQLiteStatement* insertStatement() const { return m_insertSQLStatement.get(); }

    static double wallTimeFromContinuousTime(double);
    static double continuousTimeFromWallTime(double);

    std::unique_ptr<SQLiteDatabase> m_sqliteDB;
    std::unique_ptr<SQLiteStatement> m_insertSQLStatement;
    NO_UNIQUE_ADDRESS ThreadLikeAssertion m_ownerQueue;
} DERIVED_CLASS_SWIFT_SHARED_REFERENCE(.ref, .deref);

}
