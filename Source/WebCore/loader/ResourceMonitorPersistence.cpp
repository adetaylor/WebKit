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

#include "config.h"
#include "ResourceMonitorPersistence.h"

#include "Logging.h"
#include "SQLiteStatement.h"
#include <wtf/ContinuousApproximateTime.h>
#include <wtf/FileSystem.h>
#include <wtf/MainThread.h>
#include <wtf/StdLibExtras.h>

#if ENABLE(CONTENT_EXTENSIONS)

namespace WebCore {

ResourceMonitorPersistence::ResourceMonitorPersistence()
{
    ASSERT(!isMainThread());
}

ResourceMonitorPersistence::~ResourceMonitorPersistence()
{
    assertIsCurrent(m_ownerQueue);

    if (m_sqliteDB)
        closeDatabase();
}

// FIXME: Move this to Swift when Swift can give a C++ function template an explicit template argument, as
// approximate<WallTime>() needs.
double ResourceMonitorPersistence::wallTimeFromContinuousTime(double time)
{
    return ContinuousApproximateTime::fromRawSeconds(time).approximate<WallTime>().secondsSinceEpoch().value();
}

double ResourceMonitorPersistence::continuousTimeFromWallTime(double timestamp)
{
    return ContinuousApproximateTime::fromWallTime(WallTime::fromRawSeconds(timestamp)).secondsSinceEpoch().value();
}

static String databasePath(const String& directoryPath)
{
    if (directoryPath.isEmpty())
        return SQLiteDatabase::inMemoryPath();
    return FileSystem::pathByAppendingComponent(directoryPath, "ResourceMonitorPersistence.db"_s);
}

// Swift never creates or destroys a SQLiteDatabase: its references do not own one (SQLiteDatabase.h).
bool ResourceMonitorPersistence::createDatabase(const String& directoryPath)
{
    assertIsCurrent(m_ownerQueue);

    FileSystem::makeAllDirectories(directoryPath);

    m_sqliteDB = makeUnique<SQLiteDatabase>();
    // This database is accessed from serial queue ResourceMonitorThrottlerHolder::sharedWorkQueueSingleton().
    m_sqliteDB->disableThreadingChecks();

    return protect(*m_sqliteDB)->open(databasePath(directoryPath), SQLiteDatabase::OpenMode::ReadWriteCreate, SQLiteDatabase::OpenOptions::CanSuspendWhileLocked);
}

bool ResourceMonitorPersistence::prepareInsertStatement()
{
    m_insertSQLStatement = protect(*m_sqliteDB)->prepareStatement("INSERT INTO records (host, access) VALUES (?, ?)"_s);
    return !!m_insertSQLStatement;
}

void ResourceMonitorPersistence::closeDatabase()
{
    assertIsCurrent(m_ownerQueue);

    m_insertSQLStatement = nullptr;

    if (m_sqliteDB && m_sqliteDB->isOpen()) {
        RELEASE_LOG(ResourceMonitoring, "ResourceMonitorPersistence::closeDatabase: Closing database");
        protect(*m_sqliteDB)->close();
    }

    m_sqliteDB = nullptr;
}

} // namespace WebCore

#endif
