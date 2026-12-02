/*
 * Copyright (C) 2025 Igalia, S.L. All rights reserved.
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

#include "WebExtensionSQLiteStore.h"
#include <span>
#include <wtf/Forward.h>
#include <wtf/Noncopyable.h>
#include <wtf/SwiftBridging.h>
#include <wtf/Vector.h>

namespace WebKit {

struct RegisteredScriptsLegacyRow {
    String key;
    Vector<uint8_t> script;
};

// FIXME: (rdar://170854276) Swift cannot spell a class template specialization; this alias goes when it can.
using RegisteredScriptsLegacyRowVector = Vector<RegisteredScriptsLegacyRow>;

ALWAYS_INLINE void appendRegisteredScriptsLegacyRow(RegisteredScriptsLegacyRowVector& rows, const String& key, std::span<const uint8_t> bytes NOESCAPE)
{
    rows.append({ key, Vector<uint8_t>(bytes) });
}

class SWIFT_PRIVATE_FILEID("WebKit/WebExtensionRegisteredScriptsSQLiteStore.swift") WebExtensionRegisteredScriptsSQLiteStore final : public WebExtensionSQLiteStore {
    WTF_MAKE_TZONE_ALLOCATED(WebExtensionRegisteredScriptsSQLiteStore);

public:
    template<typename... Args>
    static Ref<WebExtensionRegisteredScriptsSQLiteStore> create(Args&&... args)
    {
        return adoptRef(*new WebExtensionRegisteredScriptsSQLiteStore(std::forward<Args>(args)...));
    }
    virtual ~WebExtensionRegisteredScriptsSQLiteStore() = default;

    void addScripts(Vector<Ref<JSON::Object>> scripts, CompletionHandler<void(const String& errorMessage)>&&);
    void deleteScriptsWithIDs(Vector<String> ids, CompletionHandler<void(const String& errorMessage)>&&);
    void getScripts(CompletionHandler<void(Vector<Ref<JSON::Object>> scripts, const String& errorMessage)>&&);
    void updateScripts(Vector<Ref<JSON::Object>> scripts, CompletionHandler<void(const String& errorMessage)>&&);

protected:
    SchemaVersion migrateToCurrentSchemaVersionIfNeeded() override;

    DatabaseResult createFreshDatabaseSchema() override;
    DatabaseResult resetDatabaseSchema() override;
    bool isDatabaseEmpty() override;
    SchemaVersion currentDatabaseSchemaVersion() override;
    URL databaseURL() override;

private:
    WebExtensionRegisteredScriptsSQLiteStore(const String& uniqueIdentifier, const String& directory, bool useInMemoryDatabase);

    Vector<Ref<JSON::Object>> getScriptsWithErrorMessage(String& errorMessage);
    Vector<Ref<JSON::Object>> parseScripts(const WebExtensionStringVector&);
    void insertScript(const String& scriptID, const String& scriptData, String& errorMessage);

    // WebExtensionSQLiteStore's protected members, which Swift does not see through this class.
    WebCore::SQLiteConnection& scriptsConnection() const { return connection(); }
    String identifierForLogging() { return uniqueIdentifier(); }

    // Run on the store's queue by the methods above, in Swift.
    bool deleteScriptRows(WebExtensionStringVector ids);
    bool insertScriptRow(String key, String script);
    WebExtensionStringVector scriptRows();
    RegisteredScriptsLegacyRowVector legacyScriptRows();
    bool updateScriptRow(String key, String script);

#if PLATFORM(COCOA)
    void migrateData();
#endif
};

} // namespace WebKit
