/*
 * Copyright (C) 2015-2024 Apple Inc. All rights reserved.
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
#include "IDBBackingStoreFactories.h"

#include "IDBBackingStore.h"
#include "IDBDatabaseNameAndVersion.h"
#include "SQLiteIDBStoreTypes.h"
#include "SwiftIDBBackingStore.h"
#include "SwiftIDBTypes.h"
#include "WebCore-Swift.h"
#include <wtf/text/WTFString.h>

namespace WebCore {
namespace IDBServer {

std::unique_ptr<IDBBackingStore> makeSQLiteIDBBackingStore(const IDBDatabaseIdentifier& identifier, const String& databaseDirectory)
{
    return makeUnique<SwiftSQLiteIDBBackingStore>(identifier, databaseDirectory, false);
}

std::unique_ptr<IDBBackingStore> makeSQLiteMemoryIDBBackingStore(const IDBDatabaseIdentifier& identifier)
{
    return makeUnique<SwiftSQLiteIDBBackingStore>(identifier, emptyString(), true);
}

std::unique_ptr<IDBBackingStore> makeMemoryIDBBackingStore(const IDBDatabaseIdentifier& identifier)
{
    return makeUnique<SwiftIDBBackingStore>(identifier);
}

String fullDatabasePathForDirectory(const String& databaseDirectory)
{
#if USE(SWIFT_EMBEDDED)
    return sqliteIDBStoreFullDatabasePathForDirectory(databaseDirectory);
#else
    return SQLiteIDBStore::fullDatabasePathForDirectory(databaseDirectory);
#endif
}

std::optional<IDBDatabaseNameAndVersion> databaseNameAndVersionFromFile(const String& databasePath)
{
    // A database file at version 0 has no name and version.
#if USE(SWIFT_EMBEDDED)
    auto nameAndVersion = sqliteIDBStoreNameAndVersionFromFile(databasePath);
#else
    auto nameAndVersion = SQLiteIDBStore::nameAndVersionFromFile(databasePath);
#endif
    if (!nameAndVersion.version)
        return std::nullopt;
    return nameAndVersion;
}

uint64_t databasesSizeForDirectory(const String& directory)
{
#if USE(SWIFT_EMBEDDED)
    return sqliteIDBStoreDatabasesSizeForDirectory(directory);
#else
    return SQLiteIDBStore::databasesSizeForDirectory(directory);
#endif
}

String encodeDatabaseName(const String& databaseName)
{
#if USE(SWIFT_EMBEDDED)
    return sqliteIDBStoreEncodeDatabaseName(databaseName);
#else
    return SQLiteIDBStore::encodeDatabaseName(databaseName);
#endif
}

String decodeDatabaseName(const String& encodedDatabaseName)
{
#if USE(SWIFT_EMBEDDED)
    return sqliteIDBStoreDecodeDatabaseName(encodedDatabaseName);
#else
    return SQLiteIDBStore::decodeDatabaseName(encodedDatabaseName);
#endif
}

} // namespace IDBServer
} // namespace WebCore
