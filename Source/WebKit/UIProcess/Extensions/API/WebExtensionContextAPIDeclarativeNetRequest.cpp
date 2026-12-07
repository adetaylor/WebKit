/*
 * Copyright (C) 2024 Apple Inc. All rights reserved.
 * Copyright (C) 2025 Igalia S.L. All rights reserved.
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
#include "WebExtensionContext.h"

#if ENABLE(WK_WEB_EXTENSIONS)

#include "WebExtensionConstants.h"
#include "WebExtensionDeclarativeNetRequestSQLiteStore.h"
#include "WebExtensionPermission.h"
#include <wtf/Borrow.h>
#include <wtf/JSONValues.h>

namespace WebKit {

bool WebExtensionContext::isDeclarativeNetRequestMessageAllowed(IPC::Decoder& message)
{
    return isLoadedAndPrivilegedMessage(message) && (hasPermission(WebExtensionPermission::declarativeNetRequest()) || hasPermission(WebExtensionPermission::declarativeNetRequestWithHostAccess()));
}

WebExtensionContext::DeclarativeNetRequestValidatedRulesets WebExtensionContext::declarativeNetRequestValidateRulesetIdentifiers(const Vector<String>& rulesetIdentifiers)
{
    WebExtension::DeclarativeNetRequestRulesetVector validatedRulesets;

    RefPtr extension = m_extension;
    for (auto& identifier : borrow(rulesetIdentifiers)) {
        auto ruleset = extension->declarativeNetRequestRuleset(identifier);
        if (!ruleset)
            return toWebExtensionError("declarativeNetRequest.updateEnabledRulesets()"_s, nullString(), makeString("Failed to apply rules. Invalid ruleset id: "_s, identifier, "."_s));

        validatedRulesets.append(ruleset.value());
    }

    return validatedRulesets;
}

Ref<WebExtensionDeclarativeNetRequestSQLiteStore> WebExtensionContext::declarativeNetRequestDynamicRulesStore()
{
    if (!m_declarativeNetRequestDynamicRulesStore)
        m_declarativeNetRequestDynamicRulesStore = WebExtensionDeclarativeNetRequestSQLiteStore::create(uniqueIdentifier(), WebExtensionDeclarativeNetRequestStorageType::Dynamic, storageDirectory(), storageIsPersistent() ? WebExtensionDeclarativeNetRequestSQLiteStore::UsesInMemoryDatabase::No : WebExtensionDeclarativeNetRequestSQLiteStore::UsesInMemoryDatabase::Yes);

    return *m_declarativeNetRequestDynamicRulesStore;
}

Ref<WebExtensionDeclarativeNetRequestSQLiteStore> WebExtensionContext::declarativeNetRequestSessionRulesStore()
{
    if (!m_declarativeNetRequestSessionRulesStore)
        m_declarativeNetRequestSessionRulesStore = WebExtensionDeclarativeNetRequestSQLiteStore::create(uniqueIdentifier(), WebExtensionDeclarativeNetRequestStorageType::Session, storageDirectory(), WebExtensionDeclarativeNetRequestSQLiteStore::UsesInMemoryDatabase::Yes);

    return *m_declarativeNetRequestSessionRulesStore;
}

void WebExtensionContext::updateDeclarativeNetRequestRulesInStorage(WebExtensionDeclarativeNetRequestStorageType type, const String& apiName, JSON::Array& rulesToAdd, Vector<double> ruleIDsToRemove, DeclarativeNetRequestResultReply reply)
{
    RefPtr<WebExtensionDeclarativeNetRequestSQLiteStore> storage = type == WebExtensionDeclarativeNetRequestStorageType::Dynamic ? declarativeNetRequestDynamicRulesStore() : declarativeNetRequestSessionRulesStore();
    auto storageType = toString(type);
    auto completionHandler = reply.take();

    if (storage) {
        storage->createSavepoint([this, protectedThis = Ref { *this }, completionHandler = WTF::move(completionHandler), storage, storageType, apiName, rulesToAdd = Ref { rulesToAdd }, ruleIDsToRemove](Markable<WTF::UUID> savepointIdentifier, const String& errorMessage) mutable {
            if (!savepointIdentifier || !errorMessage.isEmpty()) {
                RELEASE_LOG_ERROR(Extensions, "Unable to create %s rules savepoint for extension %s. Error: %s", makeUTF8CString(storageType), makeUTF8CString(uniqueIdentifier()), makeUTF8CString(errorMessage));
                completionHandler(toWebExtensionError(apiName, nullString(), errorMessage));
                return;
            }

            storage->updateRulesByRemovingIDs(ruleIDsToRemove, rulesToAdd, [this, protectedThis = Ref { *this }, completionHandler = WTF::move(completionHandler), storage, storageType, apiName, savepointIdentifier = WTF::move(savepointIdentifier)](const String& errorMessage) mutable {
                if (!errorMessage.isEmpty()) {
                    RELEASE_LOG_ERROR(Extensions, "Unable to update %s rules for extension %s. Error: %s", makeUTF8CString(storageType), makeUTF8CString(uniqueIdentifier()), makeUTF8CString(errorMessage));

                    // Update was unsucessful, rollback the changes to the database.
                    storage->rollbackToSavepoint(savepointIdentifier.value(), [protectedThis = Ref { *this }, completionHandler = WTF::move(completionHandler), storageType, apiName, errorMessage](const String& savepointErrorMessage) mutable {
                        if (!savepointErrorMessage.isEmpty())
                            RELEASE_LOG_ERROR(Extensions, "Unable to rollback to %s rules savepoint for extension %s. Error: %s", makeUTF8CString(storageType), makeUTF8CString(protectedThis->uniqueIdentifier()), makeUTF8CString(savepointErrorMessage));

                        completionHandler(toWebExtensionError(apiName, nullString(), errorMessage));
                    });

                    return;
                }

                // Update was successful, load the new rules
                loadDeclarativeNetRequestRules([this, protectedThis = Ref { *this }, completionHandler = WTF::move(completionHandler), storageType, apiName, storage, savepointIdentifier = WTF::move(savepointIdentifier), errorMessage](bool success) mutable {
                    if (!success) {
                        // Load was unsucessful, rollback the changes to the database.
                        storage->rollbackToSavepoint(savepointIdentifier.value(), [this, protectedThis = Ref { *this }, completionHandler = WTF::move(completionHandler), storageType, apiName, errorMessage](const String& savepointErrorMessage) mutable {
                            if (!savepointErrorMessage.isEmpty())
                                RELEASE_LOG_ERROR(Extensions, "Unable to rollback to %s rules savepoint for extension %s. Error: %s", makeUTF8CString(storageType), makeUTF8CString(uniqueIdentifier()), makeUTF8CString(savepointErrorMessage));

                            // Load the declarativeNetRequest rules again after rolling back the dynamic update.
                            loadDeclarativeNetRequestRules([completionHandler = WTF::move(completionHandler), apiName](bool success) mutable {
                                if (!success) {
                                    completionHandler(toWebExtensionError(apiName, nullString(), "unable to load declarativeNetRequest rules"_s));
                                    return;
                                }

                                completionHandler({ });
                            });
                        });

                        return;
                    }

                    // Load was successful, commit the changes to the database.
                    storage->commitSavepoint(savepointIdentifier.value(), [protectedThis = Ref { *this }, completionHandler = WTF::move(completionHandler), storageType](const String& savepointErrorMessage) mutable {
                        if (!savepointErrorMessage.isEmpty())
                            RELEASE_LOG_ERROR(Extensions, "Unable to commit %s rules savepoint for extension %s. Error: %s", makeUTF8CString(storageType), makeUTF8CString(protectedThis->uniqueIdentifier()), makeUTF8CString(savepointErrorMessage));

                        completionHandler({ });
                    });
                });
            });
        });
    }
}

void WebExtensionContext::declarativeNetRequestGetRulesFromStorage(WebExtensionDeclarativeNetRequestStorageType type, const String& apiName, const Vector<double>& ruleIDs, DeclarativeNetRequestRulesReply reply)
{
    Ref storage = type == WebExtensionDeclarativeNetRequestStorageType::Dynamic ? declarativeNetRequestDynamicRulesStore() : declarativeNetRequestSessionRulesStore();
    storage->getRulesWithRuleIDs(ruleIDs, [protectedThis = Ref { *this }, completionHandler = reply.take(), apiName](RefPtr<JSON::Array> rules, const String& errorMessage) mutable {
        if (!errorMessage.isEmpty()) {
            completionHandler(toWebExtensionError(apiName, nullString(), errorMessage));
            return;
        }

        completionHandler(rules->toJSONString());
    });
}

Vector<double> WebExtensionContext::declarativeNetRequestStoredRuleIDs(WebExtensionDeclarativeNetRequestStorageType type, const Vector<double>& ruleIDs) const
{
    HashSet<double> storedRuleIDs;
    for (auto ruleID : ruleIDs) {
        if (declarativeNetRequestHasRule(type, ruleID))
            storedRuleIDs.add(ruleID);
    }

    return copyToVector(storedRuleIDs);
}

size_t WebExtensionContext::declarativeNetRequestMaximumNumberOfDynamicAndSessionRules()
{
    return webExtensionDeclarativeNetRequestMaximumNumberOfDynamicAndSessionRules;
}

} // namespace WebKit

#endif // ENABLE(WK_WEB_EXTENSIONS)
