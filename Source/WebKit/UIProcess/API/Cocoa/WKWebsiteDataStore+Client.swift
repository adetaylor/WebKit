// Copyright (C) 2014-2019 Apple Inc. All rights reserved.
// Copyright (C) 2026 Apple Inc. All rights reserved.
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

import Foundation
import Synchronization
import WebKit_Internal
import wtf

// The bodies of the C++ WebsiteDataStoreClientCocoa's members (WebsiteDataStoreClientCocoa.h), which message the delegate
// through the client's WKWebsiteDataStoreClientHolder: the overrides without an rvalue-reference argument (a completion
// handler or a Ref) are defined here, and each of the others is one call to a private member defined here.
//
// As in the holder, every member is nonisolated and runs on its C++ caller's thread.

extension WebKit.WebsiteDataStoreClientCocoa {
    // FIXME: Remove this when Swift reads a class that a C++ header forward-declares as the same type as its definition.
    private var delegateHolder: WKWebsiteDataStoreClientHolder? {
        m_holder.get() as AnyObject? as? WKWebsiteDataStoreClientHolder
    }

    @cxx
    @implementation
    override func didExceedMemoryFootprintThreshold(
        _ footprint: Int,
        _ domain: WTF.String,
        _ pageCount: UInt32,
        _ processLifetime: WTF.Seconds,
        _ inForeground: Bool,
        _ wasPrivateRelayed: WebCore.WasPrivateRelayed,
        _ canSuspend: CanSuspend
    ) {
        delegateHolder?
            .didExceedMemoryFootprintThreshold(
                domain: stringKeepingUnpairedSurrogates(domain),
                footprint: footprint,
                pageCount: Int(pageCount),
                processLifetime: processLifetime.seconds(),
                inForeground: inForeground,
                wasPrivateRelayed: wasPrivateRelayed == .Yes,
                canSuspend: canSuspend == .Yes
            )
    }

    @cxx
    @implementation
    override func reportServiceWorkerConsoleMessage(
        _ url: WTF.URL,
        _ origin: WebCore.SecurityOriginData,
        _ source: JSC.MessageSource,
        _ level: JSC.MessageLevel,
        _ message: WTF.String,
        _ requestIdentifier: UInt
    ) {
        delegateHolder?.reportServiceWorkerConsoleMessage(stringKeepingUnpairedSurrogates(message))
    }

    @cxx
    @implementation
    override func notifyBackgroundFetchChange(_ identifier: WTF.String, _ change: WebKit.BackgroundFetchChange) {
        let wkChange: WKBackgroundFetchChange =
            switch change {
            case .Addition: .addition
            case .Removal: .removal
            case .Update: .update
            @unknown default: .update
            }
        delegateHolder?.notifyBackgroundFetchChange(identifier: stringKeepingUnpairedSurrogates(identifier), change: wkChange)
    }

    @cxx
    @implementation
    override func didEvictDataForDomains(_ domains: WebKit.RegistrableDomainVector) {
        // FIXME: Map the domains when WTF::Vector imports as a Swift collection (it has no CxxRandomAccessCollection conformance).
        var names: [String] = []
        for index in 0..<domains.size() {
            names.append(stringKeepingUnpairedSurrogates(WebKit.WebsiteDataStoreClientCocoa.domainString(domains[index])))
        }
        delegateHolder?.didEvictDataForDomains(names)
    }

    @cxx
    @implementation
    override func navigationToNotificationActionURL(_ url: WTF.URL) {
        delegateHolder?.navigateToNotificationActionURL(url.createNSURL().get() as Foundation.URL?)
    }

    @cxx
    @implementation
    override func didAllowPrivateTokenUsageByThirdPartyForTesting(_ wasAllowed: Bool, _ resourceURL: WTF.URL) {
        delegateHolder?
            .didAllowPrivateTokenUsageByThirdPartyForTesting(wasAllowed, resourceURL: resourceURL.createNSURL().get() as Foundation.URL?)
    }

    @cxx
    @implementation
    override func hasGetDisplayedNotifications() -> Bool {
        delegateHolder?.hasGetDisplayedNotifications ?? false
    }

    @cxx
    @implementation
    override func workerUpdatedAppBadge(_ origin: WebCore.SecurityOriginData, _ badge: WebKit.OptionalUInt64) {
        delegateHolder?
            .workerUpdatedAppBadge(
                origin: wrapperOf(API.SecurityOrigin.create(origin).get()),
                badge: badge.value.map { NSNumber(value: $0) }
            )
    }

    @cxx
    @implementation
    @MainActor
    func storageSpaceRequested(
        _ topOrigin: WTF.URL,
        _ frameOrigin: WTF.URL,
        _ quota: UInt64,
        _ currentSize: UInt64,
        _ spaceRequired: UInt64,
        _ completionHandler: StorageSpaceHandlerArgument
    ) {
        guard let clientHolder = delegateHolder else {
            var handler = completionHandler.take()
            handler(WebKit.OptionalUInt64())
            return
        }
        let reply = StorageSpaceReplyToken(id: PendingWebsiteDataStoreReplies.registerStorageSpace(completionHandler.take()))
        clientHolder.requestStorageSpace(
            topOrigin: topOrigin.createNSURL().get() as Foundation.URL?,
            frameOrigin: frameOrigin.createNSURL().get() as Foundation.URL?,
            quota: Int(truncatingIfNeeded: quota),
            currentSize: Int(truncatingIfNeeded: currentSize),
            spaceRequired: Int(truncatingIfNeeded: spaceRequired),
            duplicateCallRaises: duplicateCallRaises()
        ) { quota, answered in
            reply.complete(answered ? quota : nil)
        }
    }

    @cxx
    @implementation
    @MainActor
    func backgroundFetchPermissionRequested(
        _ topOrigin: WTF.URL,
        _ frameOrigin: WTF.URL,
        _ completionHandler: BoolHandlerArgument
    ) {
        guard let clientHolder = delegateHolder else {
            var handler = completionHandler.take()
            handler(false)
            return
        }
        let reply = BackgroundFetchPermissionReplyToken(
            id: PendingWebsiteDataStoreReplies.registerBackgroundFetchPermission(completionHandler.take())
        )
        clientHolder.requestBackgroundFetchPermission(
            topOrigin: topOrigin.createNSURL().get() as Foundation.URL?,
            frameOrigin: frameOrigin.createNSURL().get() as Foundation.URL?,
            duplicateCallRaises: duplicateCallRaises()
        ) { isGranted in
            reply.complete(isGranted)
        }
    }

    @cxx
    @implementation
    override func notificationPermissions() -> NotificationPermissionMap {
        var result = NotificationPermissionMap()
        guard let permissions = delegateHolder?.notificationPermissions() else {
            return result
        }
        for (key, value) in permissions {
            let originString = Self.originStringForURLString(WTF.String(key as NSString?))
            if originString.isEmpty() {
                WebKit.LogChannel.Push().releaseLog
                    .log(
                        "[WKWebsiteDataStoreDelegate notificationPermissionsForWebsiteDataStore:] returned a URL string that could not be parsed into a security origin. Skipping."
                    )
                continue
            }
            Self.setNotificationPermission(&result, originString, value.boolValue)
        }
        return result
    }

    @cxx
    @implementation
    override func showNotification(_ data: WebCore.NotificationData) -> Bool {
        // FIXME: Remove this when Swift reads a class that a C++ header forward-declares as the same type as its definition.
        guard let notification = WebKit.createNotificationData(data).get() as AnyObject? as? _WKNotificationData else {
            return false
        }
        return delegateHolder?.showNotification(notification) ?? false
    }

    @cxx
    @implementation
    func authenticationChallengeReceived(
        _ challenge: WebKit.AuthenticationChallengeProxy,
        _ completionBox: AuthenticationChallengeHandlerBox
    ) {
        let completionHandler: @Sendable (WebKit.AuthenticationChallengeDisposition, URLCredential?) -> Void = { disposition, credential in
            dispatchToMainThread {
                let coreCredential = WebCore.Credential(credential)
                unsafe completionBox(disposition, coreCredential) // U5(main thread): the reply is run only there
            }
        }
        guard let clientHolder = delegateHolder, let nsChallenge = challenge.wrapper() as? URLAuthenticationChallenge,
            clientHolder.didReceiveAuthenticationChallenge(
                nsChallenge,
                duplicateCallRaises: duplicateCallRaises(),
                { disposition, credential in
                    completionHandler(authenticationChallengeDisposition(disposition), credential)
                }
            )
        else {
            completionHandler(.PerformDefaultHandling, nil)
            return
        }
    }

    @cxx
    @implementation
    func masterKeyRequested(_ completionBox: MasterKeyHandlerBox) {
        let completionHandler: @Sendable (Data?) -> Void = { result in
            dispatchToMainThread {
                let key = result.map { OptionalMasterKey(WTF.makeVector($0 as NSData)) } ?? OptionalMasterKey()
                unsafe completionBox(key) // U5(main thread): the reply is run only there
            }
        }
        guard let clientHolder = delegateHolder,
            clientHolder.webCryptoMasterKey(duplicateCallRaises: duplicateCallRaises(), completionHandler)
        else {
            completionHandler(nil)
            return
        }
    }

    @cxx
    @implementation
    func displayedNotificationsRequested(
        _ origin: WebCore.SecurityOriginData,
        _ completionBox: NotificationDataVectorHandlerBox
    ) {
        let completionHandler: @Sendable ([[AnyHashable: Any]]) -> Void = { notifications in
            let extracted = notifications.map(ExtractedNotificationFields.init)
            dispatchToMainThread {
                var notificationDatas = NotificationDataVector()
                for fields in extracted {
                    guard let notification = Optional(fromCxx: WebCore.NotificationData.fromDictionary(fields.toDictionary())) else {
                        fatalError("getDisplayedNotificationsForWorkerOrigin: Invalid notification dictionary passed back to WebKit")
                    }
                    notificationDatas.append(consuming: notification)
                }
                unsafe completionBox(notificationDatas) // U5(main thread): the reply is run only there
            }
        }
        guard let clientHolder = delegateHolder,
            clientHolder.getDisplayedNotifications(origin: wrapperOf(API.SecurityOrigin.create(origin).get()), completionHandler)
        else {
            completionHandler([])
            return
        }
    }

    @cxx
    @implementation
    func openWindowRequested(
        _ url: WTF.URL,
        _ origin: WebCore.SecurityOriginData,
        _ completionBox: WebPageProxyHandlerBox
    ) {
        let completionHandler: @Sendable (WKWebView?) -> Void = { newWebView in
            // The page is main-thread state, and the callback that receives it reads it at once, so both run on the main
            // thread: a reply there is handled inline, and one from another thread is moved to it first.
            let reply: @MainActor @Sendable () -> Void = {
                unsafe completionBox(newWebView?._protectedPage().get()) // U5(main thread): the reply is run only there
            }
            guard Thread.isMainThread else {
                DispatchQueue.main.async { MainActor.assumeIsolated(reply) }
                return
            }
            MainActor.assumeIsolated(reply)
        }
        guard let clientHolder = delegateHolder,
            clientHolder.openWindow(
                url.createNSURL().get() as Foundation.URL?,
                fromServiceWorkerOrigin: wrapperOf(API.SecurityOrigin.create(origin).get()),
                duplicateCallRaises: duplicateCallRaises(),
                completionHandler
            )
        else {
            completionHandler(nil)
            return
        }
    }
}

// As CompletionHandlerCallChecker: a block called more than once raises only for clients linked on or after the behavior.
private nonisolated func duplicateCallRaises() -> Bool {
    WTF.linkedOnOrAfterSDKWithBehavior(WTF.SDKAlignedBehavior.ExceptionsForDuplicateCompletionHandlerCalls)
}

// FIXME: Call WebKit::toAuthenticationChallengeDisposition (AuthenticationChallengeDispositionCocoa.mm) when Swift can.
// The delegate's block raises for any other disposition before it calls this.
private nonisolated func authenticationChallengeDisposition(
    _ disposition: URLSession.AuthChallengeDisposition
) -> WebKit.AuthenticationChallengeDisposition {
    switch disposition {
    case .useCredential: .UseCredential
    case .performDefaultHandling: .PerformDefaultHandling
    case .cancelAuthenticationChallenge: .Cancel
    case .rejectProtectionSpace: .RejectProtectionSpaceAndContinue
    @unknown default: preconditionFailure("Invalid NSURLSessionAuthChallengeDisposition (\(disposition.rawValue))")
    }
}

// A wrapper of another class is a bug that stops the process, as checked_objc_cast does.
private nonisolated func wrapperOf(_ origin: API.SecurityOrigin) -> WKSecurityOrigin {
    guard let wrapper = origin.wrapper() as? WKSecurityOrigin else {
        preconditionFailure("The security origin's wrapper is not a WKSecurityOrigin")
    }
    return wrapper
}

private nonisolated func dispatchToMainThread(_ body: @escaping @MainActor @Sendable () -> Void) {
    guard Thread.isMainThread else {
        // Safety: DispatchQueue.main executes blocks on the main thread (MainActor's executor).
        DispatchQueue.main.async { MainActor.assumeIsolated(body) }
        return
    }
    // Safety: Guarded by Thread.isMainThread immediately above.
    MainActor.assumeIsolated(body)
}

private struct ExtractedNotificationFields: Sendable {
    var defaultActionURL: String?
    var title: String?
    var body: String?
    var iconURL: String?
    var tag: String?
    var language: String?
    var origin: String?
    var serviceWorkerRegistrationURL: String?
    var uuidString: String?
    var contextUUIDString: String?
    var sessionID: UInt64?
    var creationTime: Double?
    var data: Data?
    var direction: UInt?
    var silent: Bool?

    init(_ dictionary: [AnyHashable: Any]) {
        defaultActionURL = dictionary["WebNotificationDefaultActionURLKey"] as? String
        title = dictionary["WebNotificationTitleKey"] as? String
        body = dictionary["WebNotificationBodyKey"] as? String
        iconURL = dictionary["WebNotificationIconURLKey"] as? String
        tag = dictionary["WebNotificationTagKey"] as? String
        language = dictionary["WebNotificationLanguageKey"] as? String
        origin = dictionary["WebNotificationOriginKey"] as? String
        serviceWorkerRegistrationURL = dictionary["WebNotificationServiceWorkerRegistrationURLKey"] as? String
        uuidString = dictionary["WebNotificationUUIDStringKey"] as? String
        contextUUIDString = dictionary["WebNotificationContextUUIDStringKey"] as? String
        sessionID = (dictionary["WebNotificationSessionIDKey"] as? NSNumber)?.uint64Value
        creationTime = (dictionary["WebNotificationCreationTimeKey"] as? NSNumber)?.doubleValue
        data = dictionary["WebNotificationDataKey"] as? Data
        direction = (dictionary["WebNotificationDirectionKey"] as? NSNumber)?.uintValue
        silent = (dictionary["WebNotificationSilentKey"] as? NSNumber)?.boolValue
    }

    func toDictionary() -> [AnyHashable: Any] {
        var result: [AnyHashable: Any] = [:]
        if let defaultActionURL { result["WebNotificationDefaultActionURLKey"] = defaultActionURL }
        if let title { result["WebNotificationTitleKey"] = title }
        if let body { result["WebNotificationBodyKey"] = body }
        if let iconURL { result["WebNotificationIconURLKey"] = iconURL }
        if let tag { result["WebNotificationTagKey"] = tag }
        if let language { result["WebNotificationLanguageKey"] = language }
        if let origin { result["WebNotificationOriginKey"] = origin }
        if let serviceWorkerRegistrationURL {
            result["WebNotificationServiceWorkerRegistrationURLKey"] = serviceWorkerRegistrationURL
        }
        if let uuidString { result["WebNotificationUUIDStringKey"] = uuidString }
        if let contextUUIDString { result["WebNotificationContextUUIDStringKey"] = contextUUIDString }
        if let sessionID { result["WebNotificationSessionIDKey"] = NSNumber(value: sessionID) }
        if let creationTime { result["WebNotificationCreationTimeKey"] = NSNumber(value: creationTime) }
        if let data { result["WebNotificationDataKey"] = data }
        if let direction { result["WebNotificationDirectionKey"] = NSNumber(value: direction) }
        if let silent { result["WebNotificationSilentKey"] = NSNumber(value: silent) }
        return result
    }
}

@MainActor
private final class StorageSpaceHandlerHolder {
    var handler: WebKit.WebsiteDataStoreClientCocoa.StorageSpaceHandler?

    init(_ handler: consuming WebKit.WebsiteDataStoreClientCocoa.StorageSpaceHandler) {
        self.handler = Optional(consume handler)
    }
}

@MainActor
private final class BackgroundFetchHandlerHolder {
    var handler: WTF.BoolCompletionHandler?

    init(_ handler: consuming WTF.BoolCompletionHandler) {
        self.handler = Optional(consume handler)
    }
}

@MainActor
private enum PendingWebsiteDataStoreReplies {
    private static var nextID: UInt64 = 0
    private static var storageSpaceHandlers: [UInt64: StorageSpaceHandlerHolder] = [:]
    private static var backgroundFetchHandlers: [UInt64: BackgroundFetchHandlerHolder] = [:]

    static func registerStorageSpace(_ handler: consuming WebKit.WebsiteDataStoreClientCocoa.StorageSpaceHandler) -> UInt64 {
        nextID &+= 1
        let id = nextID
        storageSpaceHandlers[id] = StorageSpaceHandlerHolder(consume handler)
        return id
    }

    static func completeStorageSpace(_ id: UInt64, quota: UInt64?) {
        guard let holder = storageSpaceHandlers.removeValue(forKey: id), var handler = holder.handler.take() else {
            return
        }
        handler(quota.map { WebKit.OptionalUInt64($0) } ?? WebKit.OptionalUInt64())
    }

    static func dropStorageSpace(_ id: UInt64) {
        _ = storageSpaceHandlers.removeValue(forKey: id)
    }

    static func registerBackgroundFetchPermission(_ handler: consuming WTF.BoolCompletionHandler) -> UInt64 {
        nextID &+= 1
        let id = nextID
        backgroundFetchHandlers[id] = BackgroundFetchHandlerHolder(consume handler)
        return id
    }

    static func completeBackgroundFetchPermission(_ id: UInt64, isGranted: Bool) {
        guard let holder = backgroundFetchHandlers.removeValue(forKey: id), var handler = holder.handler.take() else {
            return
        }
        handler(isGranted)
    }

    static func dropBackgroundFetchPermission(_ id: UInt64) {
        _ = backgroundFetchHandlers.removeValue(forKey: id)
    }
}

private final class StorageSpaceReplyToken: Sendable {
    private let id: UInt64
    private let didFinish = Atomic<Bool>(false)

    init(id: UInt64) {
        self.id = id
    }

    func complete(_ quota: UInt64?) {
        guard !didFinish.exchange(true, ordering: .acquiringAndReleasing) else {
            return
        }
        let id = self.id
        dispatchToMainThread {
            PendingWebsiteDataStoreReplies.completeStorageSpace(id, quota: quota)
        }
    }

    deinit {
        guard !didFinish.exchange(true, ordering: .acquiringAndReleasing) else {
            return
        }
        let id = self.id
        dispatchToMainThread {
            PendingWebsiteDataStoreReplies.dropStorageSpace(id)
        }
    }
}

private final class BackgroundFetchPermissionReplyToken: Sendable {
    private let id: UInt64
    private let didFinish = Atomic<Bool>(false)

    init(id: UInt64) {
        self.id = id
    }

    func complete(_ isGranted: Bool) {
        guard !didFinish.exchange(true, ordering: .acquiringAndReleasing) else {
            return
        }
        let id = self.id
        dispatchToMainThread {
            PendingWebsiteDataStoreReplies.completeBackgroundFetchPermission(id, isGranted: isGranted)
        }
    }

    deinit {
        guard !didFinish.exchange(true, ordering: .acquiringAndReleasing) else {
            return
        }
        let id = self.id
        dispatchToMainThread {
            PendingWebsiteDataStoreReplies.dropBackgroundFetchPermission(id)
        }
    }
}
