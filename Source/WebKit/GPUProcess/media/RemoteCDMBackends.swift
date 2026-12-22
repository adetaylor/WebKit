// Copyright (C) 2020-2026 Apple Inc. All rights reserved.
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

#if ENABLE_GPU_PROCESS && ENABLE_ENCRYPTED_MEDIA && ENABLE_GPU_PROCESS_CDM_SWIFT

import Foundation
import os
@_spi(WebKitGPU) internal import WebCore
import WebCoreEME
import WebCore_Private.Core.MediaParsersCxxBridging
import WebCore_Private.Core.CDMInstanceFairPlayStreamingAVFObjC
import WebKit_Internal
import wtf

// The CDM instances and sessions behind the Swift receivers: ClearKey's are WebCoreEME's, and FairPlay Streaming's are
// WebCore's Swift FairPlayInstance and FairPlaySessions, whose instance a C++ CDMInstance owns.

typealias RemoteCDMKeyStatuses = [(WebCore.SharedBuffer, IPCTypes.CDMKeyStatus)]
typealias RemoteCDMMessage = (IPCTypes.CDMMessageType, WebCore.SharedBuffer)
typealias RemoteCDMLicense = (message: WebCore.SharedBuffer?, sessionId: String?, needsIndividualization: Bool, succeeded: Bool)
typealias RemoteCDMLicenseUpdate = (
    sessionWasClosed: Bool, changedKeys: RemoteCDMKeyStatuses?, changedExpiration: Double?, message: RemoteCDMMessage?, succeeded: Bool
)
typealias RemoteCDMLoadedSession = (
    changedKeys: RemoteCDMKeyStatuses?, changedExpiration: Double?, message: RemoteCDMMessage?, succeeded: Bool,
    loadFailure: IPCTypes.CDMInstanceSessionLoadFailure
)
typealias RemoteCDMRemovedSessionData = (changedKeys: RemoteCDMKeyStatuses, message: WebCore.SharedBuffer?, succeeded: Bool)

@MainActor
protocol RemoteCDMInstanceBackend: AnyObject {
    func initialize(
        _ configuration: IPCTypes.CDMKeySystemConfiguration,
        distinctiveIdentifiersAllowed: Bool,
        persistentStateAllowed: Bool
    ) async -> Bool
    func setServerCertificate(_ certificate: WebCore.SharedBuffer) async -> Bool
    // Only C++ instances store anything.
    var usesStorageDirectory: Bool { get }
    // The C++ instance, which the media players use.
    var cxxInstance: WebCore.CDMInstance? { get }
    func setStorageDirectory(_ directory: String)
    // A session, which tells the web process's RemoteCDMInstanceSession with that identifier, on connection, what it
    // reports while cdm exists.
    func makeSession(
        identifier: UInt64,
        cdm: RemoteCDMProxy,
        connection: IPC.Connection,
        logIdentifier: UInt64
    ) -> (any RemoteCDMSessionBackend)?
}

@MainActor
protocol RemoteCDMSessionBackend: AnyObject {
    func setLogIdentifier(_ logIdentifier: UInt64)
    func requestLicense(
        _ type: IPCTypes.CDMSessionType,
        _ keyGroupingStrategy: IPCTypes.CDMKeyGroupingStrategy,
        _ initDataType: String?,
        _ initData: WebCore.SharedBuffer
    ) async -> RemoteCDMLicense
    func updateLicense(
        _ sessionId: String?,
        _ type: IPCTypes.CDMSessionType,
        _ response: WebCore.SharedBuffer
    ) async -> RemoteCDMLicenseUpdate
    func loadSession(_ type: IPCTypes.CDMSessionType, _ sessionId: String?, _ origin: String?) async -> RemoteCDMLoadedSession
    func closeSession(_ sessionId: String?) async
    func removeSessionData(_ sessionId: String?, _ type: IPCTypes.CDMSessionType) async -> RemoteCDMRemovedSessionData
    func storeRecordOfKeyUsage(_ sessionId: String?)
}

let remoteCDMNoLicense: RemoteCDMLicense = (nil, "", false, false)
let remoteCDMFailedUpdate: RemoteCDMLicenseUpdate = (false, nil, nil, nil, false)
let remoteCDMNotLoaded: RemoteCDMLoadedSession = (nil, nil, nil, false, .mismatchedSessionType)

// MARK: ClearKey

final class ClearKeyInstanceBackend: RemoteCDMInstanceBackend {
    private let instance = ClearKeyInstance()

    func initialize(
        _ configuration: IPCTypes.CDMKeySystemConfiguration,
        distinctiveIdentifiersAllowed: Bool,
        persistentStateAllowed: Bool
    ) async -> Bool {
        ClearKey.initializationSucceeds(
            allowsDistinctiveIdentifiers: distinctiveIdentifiersAllowed,
            allowsPersistentState: persistentStateAllowed
        )
    }

    func setServerCertificate(_ certificate: WebCore.SharedBuffer) async -> Bool {
        ClearKey.supportsServerCertificates
    }

    var usesStorageDirectory: Bool {
        false
    }

    var cxxInstance: WebCore.CDMInstance? {
        nil
    }

    func setStorageDirectory(_ directory: String) {
    }

    func makeSession(
        identifier: UInt64,
        cdm: RemoteCDMProxy,
        connection: IPC.Connection,
        logIdentifier: UInt64
    ) -> (any RemoteCDMSessionBackend)? {
        ClearKeySessionBackend(instance.makeSession())
    }
}

final class ClearKeySessionBackend: RemoteCDMSessionBackend {
    private let session: ClearKeySession

    init(_ session: ClearKeySession) {
        self.session = session
    }

    func setLogIdentifier(_ logIdentifier: UInt64) {
    }

    func requestLicense(
        _ type: IPCTypes.CDMSessionType,
        _ keyGroupingStrategy: IPCTypes.CDMKeyGroupingStrategy,
        _ initDataType: String?,
        _ initData: WebCore.SharedBuffer
    ) async -> RemoteCDMLicense {
        let initDataBytes = remoteCDMBytes(initData)
        let bytes: Span<UInt8> = initDataBytes.span()
        let initDataType = ClearKey.initDataType(initDataType)
        // The check CDMPrivate::supportsInitData() makes.
        guard ClearKey.supportsInitData(initDataType, bytes) else {
            return remoteCDMNoLicense
        }
        let (request, sessionID) = session.requestLicense(initDataType, bytes)
        switch request {
        case .initData:
            return (initData, sessionID, false, true)
        case .message(let message):
            return (remoteCDMBuffer(message.span), sessionID, false, true)
        }
    }

    // A response that isn't a JSON object fails here as CDMPrivate::sanitizeResponse() made it fail.
    func updateLicense(
        _ sessionId: String?,
        _ type: IPCTypes.CDMSessionType,
        _ response: WebCore.SharedBuffer
    ) async -> RemoteCDMLicenseUpdate {
        let responseBytes = remoteCDMBytes(response)
        let update = session.updateLicense(responseBytes.span())
        return (update.sessionWasClosed, update.changedKeys.map(remoteCDMKeyStatuses), nil, nil, update.succeeded)
    }

    func loadSession(_ type: IPCTypes.CDMSessionType, _ sessionId: String?, _ origin: String?) async -> RemoteCDMLoadedSession {
        // The check CDMPrivate::sanitizeSessionId() makes.
        guard ClearKey.isValidSessionID(sessionId) else {
            return remoteCDMNotLoaded
        }
        return (remoteCDMKeyStatuses(session.loadSession()), nil, nil, true, .none)
    }

    func closeSession(_ sessionId: String?) async {
    }

    func removeSessionData(_ sessionId: String?, _ type: IPCTypes.CDMSessionType) async -> RemoteCDMRemovedSessionData {
        let removed = session.removeSessionData()
        return (remoteCDMKeyStatuses(removed.keys), remoteCDMBuffer(removed.message.span), true)
    }

    func storeRecordOfKeyUsage(_ sessionId: String?) {
    }
}

// MARK: FairPlay Streaming

// FairPlay Streaming's instance. A C++ CDMInstance, through which AVFoundation's players attach its keys to their
// samples, and which configures it and its storage; the certificate and the sessions are its Swift FairPlayInstance's.
// On Cocoa, it is the GPU process's only C++ CDM instance: ClearKey's is Swift.
@MainActor
final class FairPlayCDMInstanceBackend: RemoteCDMInstanceBackend {
    // The C++ CDMInstance's key system.
    let keySystem: String

    let cxxInstance: WebCore.CDMInstance?
    private let fairPlayInstance: FairPlayInstance
    // What the instance tells the web process: it holds this weakly.
    private let initializationDataHost: RemoteFairPlayInstanceHost

    init(
        cdm: RemoteCDMProxy,
        gpuConnection: WebKit.GPUConnectionToWebProcess,
        mediaKeysHashSalt: String?,
        logIdentifier: UInt64,
        connection: IPC.Connection,
        identifier: UInt64
    ) {
        let created = WebCore.CDMInstanceFairPlayStreamingAVFObjC.create(
            gpuConnection.logger(),
            IPCCoding.WTFString.cxxString(mediaKeysHashSalt)
        )
        let createdInstance = created.ptr()
        createdInstance.setLogIdentifier(logIdentifier)
        let instance: WebCore.CDMInstance = createdInstance
        guard let fairPlayInstance = FairPlayInstance.instance(forToken: createdInstance.swiftToken()) else {
            preconditionFailure("A FairPlay instance registers its Swift instance when it is created")
        }
        let host = RemoteFairPlayInstanceHost(connection: connection, identifier: identifier, cdm: cdm)
        fairPlayInstance.initializationDataHost = host
        self.cxxInstance = instance
        self.keySystem = Self.readKeySystem(of: instance)
        self.fairPlayInstance = fairPlayInstance
        self.initializationDataHost = host
    }

    // Safety: the FairPlay instance's key system is a never-destroyed static string, and the read copies it before the call returns.
    // FIXME: Remove the #else branch when WebKit no longer builds its Swift with Swift 6.3.
    private static func readKeySystem(of instance: WebCore.CDMInstance) -> String {
        #if compiler(>=6.2) && hasFeature(ImportUnsafeCxxMethodsAsAlwaysUnsafe)
        let name = unsafe instance.keySystem().pointee
        #else
        let name = unsafe instance.__keySystemUnsafe().pointee
        #endif
        return IPCCoding.WTFString.swiftString(name) ?? ""
    }

    func initialize(
        _ configuration: IPCTypes.CDMKeySystemConfiguration,
        distinctiveIdentifiersAllowed: Bool,
        persistentStateAllowed: Bool
    ) async -> Bool {
        fairPlayInstance.initialize(EMEKeySystemConfiguration(configuration), allowsPersistentState: persistentStateAllowed)
    }

    func setServerCertificate(_ certificate: WebCore.SharedBuffer) async -> Bool {
        let bytes = remoteCDMBytes(certificate)
        fairPlayInstance.setServerCertificate(Data(contiguousBytes(bytes.span())))
        return true
    }

    var usesStorageDirectory: Bool {
        true
    }

    func setStorageDirectory(_ directory: String) {
        fairPlayInstance.setStorageDirectory(directory)
    }

    func makeSession(
        identifier: UInt64,
        cdm: RemoteCDMProxy,
        connection: IPC.Connection,
        logIdentifier: UInt64
    ) -> (any RemoteCDMSessionBackend)? {
        let host = RemoteFairPlaySessionHost(
            connection: connection,
            identifier: identifier,
            cdm: cdm,
            logger: fairPlayInstance.logger,
            logIdentifier: logIdentifier
        )
        return FairPlayCDMSessionBackend(fairPlayInstance.makeSession(host: host), host)
    }
}

// What a FairPlay instance reports, sent to the web process's RemoteCDMInstance, as the C++ CDMInstanceClient of the
// registry sent it, until the web process removes the CDM that made the instance.
final class RemoteFairPlayInstanceHost: FairPlayInstanceHosting {
    private let connection: IPC.Connection
    private let identifier: UInt64
    private weak var cdm: RemoteCDMProxy?

    init(connection: IPC.Connection, identifier: UInt64, cdm: RemoteCDMProxy) {
        self.connection = connection
        self.identifier = identifier
        self.cdm = cdm
    }

    func unrequestedInitializationDataReceived(_ initDataType: String, _ initData: Span<UInt8>) {
        guard cdm != nil else {
            return
        }
        Messages.RemoteCDMInstance.sendUnrequestedInitializationDataReceived(
            connection,
            identifier,
            IPCCoding.WTFString.cxxString(initDataType),
            remoteCDMBuffer(initData)
        )
    }
}

// What a FairPlay session reports, sent to the web process's RemoteCDMInstanceSession, as the C++
// CDMInstanceSessionClient of the registry sent it.
final class RemoteFairPlaySessionHost: FairPlaySessionHosting {
    private let connection: IPC.Connection
    private let identifier: UInt64
    private weak var cdm: RemoteCDMProxy?
    private let logger: WTF.Logger?
    // The context of the session's lines, built once for each identifier.
    private var storedLogContext: WTF.LogContext?
    var logIdentifier: UInt64 {
        didSet {
            storedLogContext = Self.logContext(logger, logIdentifier)
        }
    }

    init(connection: IPC.Connection, identifier: UInt64, cdm: RemoteCDMProxy, logger: WTF.Logger?, logIdentifier: UInt64) {
        self.logger = logger
        self.connection = connection
        self.identifier = identifier
        self.cdm = cdm
        self.logIdentifier = logIdentifier
        self.storedLogContext = Self.logContext(logger, logIdentifier)
    }

    var hasSessionClient: Bool {
        cdm != nil
    }

    func sendSessionMessage(_ type: WebCore.CDMMessageType, _ message: Span<UInt8>) {
        guard hasSessionClient, let messageType = IPCTypes.CDMMessageType(rawValue: type.rawValue) else {
            return
        }
        RemoteCDMInstanceSessionProxy.RemoteCDMInstanceSessionMessages.sendMessage(
            on: connection,
            to: identifier,
            type: messageType,
            message: remoteCDMBuffer(message)
        )
    }

    func sessionIdentifierChanged(_ sessionId: String) {
        guard hasSessionClient else {
            return
        }
        RemoteCDMInstanceSessionProxy.RemoteCDMInstanceSessionMessages.sessionIdChanged(
            on: connection,
            to: identifier,
            sessionId: sessionId
        )
    }

    func sessionKeyStatusesChanged(_ keyIDs: Span<UInt8>, _ keyIDSizes: Span<UInt32>, _ statuses: Span<UInt8>) {
        guard hasSessionClient else {
            return
        }
        RemoteCDMInstanceSessionProxy.RemoteCDMInstanceSessionMessages.updateKeyStatuses(
            on: connection,
            to: identifier,
            keyStatuses: fairPlayKeyStatuses(keyIDs, keyIDSizes, statuses)
        )
    }

    func logContext(_ level: WTFLogLevel) -> WTF.LogContext? {
        storedLogContext?.willLog(level) == true ? storedLogContext : nil
    }

    private static func logContext(_ logger: WTF.Logger?, _ logIdentifier: UInt64) -> WTF.LogContext? {
        guard let logger else {
            return nil
        }
        return WTF.LogContext(logger: logger, channel: WebKit.LogChannel.EME(), className: "FairPlaySession", identifier: logIdentifier)
    }
}

// A key status list as FairPlaySessionHosting lists it, as the C++ keyStatuses() of CDMInstanceFairPlayStreamingAVFObjC.mm
// reads it.
private func fairPlayKeyStatuses(_ keyIDs: Span<UInt8>, _ keyIDSizes: Span<UInt32>, _ statuses: Span<UInt8>) -> RemoteCDMKeyStatuses {
    var result: RemoteCDMKeyStatuses = []
    var offset = 0
    for index in 0..<min(keyIDSizes.count, statuses.count) {
        let size = min(Int(keyIDSizes[index]), keyIDs.count - offset)
        let range = offset..<offset + size
        // The key ID is consumed whatever its status.
        offset += size
        guard let status = IPCTypes.CDMKeyStatus(rawValue: statuses[index]) else {
            continue
        }
        result.append((remoteCDMBuffer(keyIDs.extracting(range)), status))
    }
    return result
}

// Key statuses of released keys, whose IDs the expired session reports don't have.
private func releasedKeyStatuses(_ count: Int) -> RemoteCDMKeyStatuses {
    (0..<count).map { _ in (remoteCDMBuffer(Span()), .released) }
}

private func fairPlaySessionType(_ type: IPCTypes.CDMSessionType) -> WebCore.CDMSessionType {
    switch type {
    case .temporary:
        .Temporary
    case .persistentUsageRecord:
        .PersistentUsageRecord
    case .persistentLicense:
        .PersistentLicense
    }
}

// A license request's completion, for the reply of RequestLicense, which a session that ends without completing it
// fails.
private final class FairPlayLicenseRequest: FairPlayLicenseRequestCompleting {
    private var continuation: CheckedContinuation<RemoteCDMLicense, Never>?

    init(_ continuation: CheckedContinuation<RemoteCDMLicense, Never>) {
        self.continuation = continuation
    }

    deinit {
        continuation?.resume(returning: remoteCDMNoLicense)
    }

    func completeLicenseRequest(_ message: Span<UInt8>, _ sessionId: String?, _ succeeded: Bool) {
        continuation.take()?.resume(returning: (remoteCDMBuffer(message), sessionId, false, succeeded))
    }
}

// A license update's completion, for the reply of UpdateLicense.
private final class FairPlayLicenseUpdate: FairPlayLicenseUpdateCompleting {
    private var continuation: CheckedContinuation<RemoteCDMLicenseUpdate, Never>?

    init(_ continuation: CheckedContinuation<RemoteCDMLicenseUpdate, Never>) {
        self.continuation = continuation
    }

    deinit {
        continuation?.resume(returning: remoteCDMFailedUpdate)
    }

    func failLicenseUpdate(sessionWasClosed: Bool) {
        continuation.take()?.resume(returning: (sessionWasClosed, nil, nil, nil, false))
    }

    func succeedLicenseUpdate() {
        continuation.take()?.resume(returning: (false, nil, nil, nil, true))
    }

    func succeedLicenseUpdate(keyIDs: Span<UInt8>, keyIDSizes: Span<UInt32>, statuses: Span<UInt8>) {
        continuation.take()?.resume(returning: (false, fairPlayKeyStatuses(keyIDs, keyIDSizes, statuses), nil, nil, true))
    }

    func succeedLicenseUpdate(messageType: WebCore.CDMMessageType, message: Span<UInt8>) {
        guard let type = IPCTypes.CDMMessageType(rawValue: messageType.rawValue) else {
            failLicenseUpdate(sessionWasClosed: false)
            return
        }
        continuation.take()?.resume(returning: (false, nil, nil, (type, remoteCDMBuffer(message)), true))
    }
}

@MainActor
final class FairPlayCDMSessionBackend: RemoteCDMSessionBackend {
    private let session: FairPlaySession
    private let host: RemoteFairPlaySessionHost

    init(_ session: FairPlaySession, _ host: RemoteFairPlaySessionHost) {
        self.session = session
        self.host = host
    }

    func setLogIdentifier(_ logIdentifier: UInt64) {
        host.logIdentifier = logIdentifier
    }

    func requestLicense(
        _ type: IPCTypes.CDMSessionType,
        _ keyGroupingStrategy: IPCTypes.CDMKeyGroupingStrategy,
        _ initDataType: String?,
        _ initData: WebCore.SharedBuffer
    ) async -> RemoteCDMLicense {
        let bytes = remoteCDMBytes(initData)
        // The check CDMPrivate::supportsInitData() makes.
        guard FairPlayCDM.supportsInitData(initDataType, bytes.span()) else {
            return remoteCDMNoLicense
        }
        let initDataBytes = contiguousBytes(bytes.span())
        return await withCheckedContinuation { continuation in
            session.requestLicense(
                fairPlaySessionType(type),
                builtInKeyGrouping: keyGroupingStrategy == .builtIn,
                initDataType: initDataType ?? "",
                initData: initDataBytes,
                callback: FairPlayLicenseRequest(continuation)
            )
        }
    }

    // FairPlay Streaming keeps responses and session IDs as they are (FairPlayCDM).
    func updateLicense(
        _ sessionId: String?,
        _ type: IPCTypes.CDMSessionType,
        _ response: WebCore.SharedBuffer
    ) async -> RemoteCDMLicenseUpdate {
        let bytes = remoteCDMBytes(response)
        let responseBytes = contiguousBytes(bytes.span())
        return await withCheckedContinuation { continuation in
            session.updateLicense(responseBytes, callback: FairPlayLicenseUpdate(continuation))
        }
    }

    // A load that FairPlay doesn't handle, of a session that isn't a persistent usage record, which the web process
    // never asks for, fails.
    func loadSession(_ type: IPCTypes.CDMSessionType, _ sessionId: String?, _ origin: String?) async -> RemoteCDMLoadedSession {
        switch session.loadSession(fairPlaySessionType(type), sessionId: sessionId ?? "") {
        case .notHandled:
            return remoteCDMNotLoaded
        case .succeeded(let releasedKeyCount):
            return (releasedKeyStatuses(releasedKeyCount), nil, nil, true, .none)
        case .mismatchedSessionType:
            return (nil, nil, nil, false, .mismatchedSessionType)
        case .noSessionData:
            return (nil, nil, nil, false, .noSessionData)
        }
    }

    func closeSession(_ sessionId: String?) async {
        session.closeSession()
    }

    func removeSessionData(_ sessionId: String?, _ type: IPCTypes.CDMSessionType) async -> RemoteCDMRemovedSessionData {
        let removed = session.removeSessionData(fairPlaySessionType(type), sessionId: sessionId ?? "")
        return (
            releasedKeyStatuses(removed.releasedKeyCount), removed.message.map { remoteCDMBuffer($0.span) },
            removed.succeeded
        )
    }

    // Key usage is stored as it happens.
    func storeRecordOfKeyUsage(_ sessionId: String?) {
    }
}

// The bytes of a span, in a Swift array.
private func contiguousBytes(_ bytes: Span<UInt8>) -> ContiguousArray<UInt8> {
    var result = ContiguousArray<UInt8>()
    result.reserveCapacity(bytes.count)
    for index in bytes.indices {
        result.append(bytes[index])
    }
    return result
}

// MARK: Bytes

// The bytes of a buffer from IPC.
func remoteCDMBytes(_ buffer: WebCore.SharedBuffer) -> WebKit.RemoteCDMBytes {
    WebKit.remoteCDMBufferBytes(buffer)
}

// A buffer for a reply, holding a copy of the bytes.
func remoteCDMBuffer(_ bytes: Span<UInt8>) -> WebCore.SharedBuffer {
    var vector = WebCore.MediaParserByteVector()
    WebCore.appendBytes(&vector, bytes)
    let buffer = WebCore.SharedBuffer.create(consuming: vector)
    return buffer.ptr()
}

func remoteCDMKeyStatuses(_ keys: [EMEKeyIDStatus]) -> RemoteCDMKeyStatuses {
    keys.map { key in
        let status: IPCTypes.CDMKeyStatus =
            switch key.status {
            case .usable:
                .usable
            case .released:
                .released
            }
        return (remoteCDMBuffer(key.keyID.span), status)
    }
}

#endif // ENABLE_GPU_PROCESS && ENABLE_ENCRYPTED_MEDIA && ENABLE_GPU_PROCESS_CDM_SWIFT
