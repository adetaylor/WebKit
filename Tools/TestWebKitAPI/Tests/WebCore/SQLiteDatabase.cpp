/*
 * Copyright (C) 2026 Apple Inc. All rights reserved.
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

#include "Helpers/Test.h"
#include <WebCore/SQLiteDatabase.h>
#include <wtf/text/WTFString.h>

namespace TestWebKitAPI {

using namespace WebCore;

TEST(SQLiteDatabase, IndexExistsForString)
{
    auto database = makeUniqueRef<SQLiteDatabase>();

    // A database that is not open has no index.
    EXPECT_FALSE(database->indexExistsForString("RecordsByName"_str));

    ASSERT_TRUE(database->open(SQLiteDatabase::inMemoryPath()));
    ASSERT_TRUE(database->executeCommand("CREATE TABLE Records (name TEXT)"_s));
    ASSERT_TRUE(database->executeCommand("CREATE INDEX RecordsByName ON Records (name)"_s));

    // Each answer is the StringView form's, a null name acting as a null view.
    for (auto& name : { String(), emptyString(), "RecordsByName"_str, "RecordsByNam"_str, "Records"_str, "Missing"_str })
        EXPECT_EQ(database->indexExistsForString(name), database->indexExists(name.isNull() ? StringView() : StringView(name)));

    EXPECT_TRUE(database->indexExistsForString("RecordsByName"_str));
    EXPECT_FALSE(database->indexExistsForString(String()));
    EXPECT_FALSE(database->indexExistsForString(emptyString()));
    // A table is not an index.
    EXPECT_FALSE(database->indexExistsForString("Records"_str));
    EXPECT_TRUE(database->tableExistsForString("Records"_str));

    ASSERT_TRUE(database->executeCommand("DROP INDEX RecordsByName"_s));
    EXPECT_FALSE(database->indexExistsForString("RecordsByName"_str));
}

} // namespace TestWebKitAPI
