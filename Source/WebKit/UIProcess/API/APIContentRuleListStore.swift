// Copyright (C) 2015 Apple Inc. All rights reserved.
// Copyright (C) 2015-2022 Apple Inc. All rights reserved.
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

#if !hasFeature(Embedded)
import Dispatch
#endif
internal import Synchronization
internal import WebCore_Private
internal import WebCore_Private.Core.ContentExtensionCompiler
internal import WebCore_Private.Core.ContentExtensionError
internal import WebCore_Private.Core.ContentExtensionParser
internal import WebCore_Private.Core.ContentExtensionsSwiftTypes
internal import WebKit_Internal
internal import wtf

#if canImport(os)
import Foundation
import os
#endif

/// A WTF string's characters as Swift values, to take to a store's queue or back: null, Latin-1 or UTF-16.
enum ContentRuleListStoreString: Sendable {
    case null
    case latin1([UInt8])
    case utf16([UInt16])

    init(_ string: borrowing WTF.String) {
        if string.isNull() {
            self = .null
        } else if string.is8Bit() {
            let latin1: Span<WTF.Latin1Character> = string.span8()
            self = .latin1((0..<latin1.count).map { latin1[$0].value })
        } else {
            let utf16: Span<UInt16> = string.checkedSpan16()
            self = .utf16((0..<utf16.count).map { utf16[$0] })
        }
    }

    var wtfString: WTF.String {
        switch self {
        case .null:
            WTF.String()
        case .latin1(let bytes) where bytes.isEmpty:
            WTF.String("")
        case .utf16(let units) where units.isEmpty:
            WTF.String("")
        case .latin1(let bytes):
            WTF.String(WTF.latin1CharactersOfBytes(bytes.span))
        case .utf16(let units):
            WTF.String(units.span)
        }
    }

    /// The UTF-16 code units, which compare as WTF strings do: an 8-bit and a 16-bit string of the same characters
    /// are equal.
    var codeUnits: [UInt16] {
        switch self {
        case .null:
            []
        case .latin1(let bytes):
            bytes.map { UInt16($0) }
        case .utf16(let units):
            units
        }
    }

    /// Whether the string is null or has no characters.
    var isEmpty: Bool {
        switch self {
        case .null:
            true
        case .latin1(let bytes):
            bytes.isEmpty
        case .utf16(let units):
            units.isEmpty
        }
    }

    /// The characters after `prefix`, an ASCII string, or nil when the string does not start with it.
    func dropping(asciiPrefix prefix: [UInt8]) -> ContentRuleListStoreString? {
        switch self {
        case .null:
            nil
        case .latin1(let bytes):
            bytes.starts(with: prefix) ? .latin1(Array(bytes.dropFirst(prefix.count))) : nil
        case .utf16(let units):
            units.starts(with: prefix.map { UInt16($0) }) ? .utf16(Array(units.dropFirst(prefix.count))) : nil
        }
    }
}

private let constructedPathPrefix = Array("ContentRuleList-".utf8)

/// What a lookup or a compile gives its callback: the rule list in the file the job mapped, or the store's error
/// or the compiler's (`ContentExtensionError`), by value.
enum ContentRuleListStoreRuleListResult: Sendable {
    case failed(storeError: UInt8, compilerError: Int32)
    case mapped(identifier: ContentRuleListStoreString, sections: ContentRuleListFileSectionSizes)

    static func storeError(_ error: API.ContentRuleListStore.Error) -> Self {
        .failed(storeError: error.rawValue, compilerError: 0)
    }
}

/// The rule list file at `path`, mapped into `mappedFile`, or why it cannot be used: or, when it is of another
/// version or damaged but keeps its source, that source to compile again.
///
/// Runs on a store's queue.
private func lookUpContentRuleList(
    atPath path: WTF.String,
    identifier: ContentRuleListStoreString,
    request: ContentRuleListStoreRequest,
    mappedFile: inout WebKit.NetworkCache.Data
) -> ContentRuleListStoreReply {
    let failure = ContentRuleListStoreReply.ruleList(request: request, result: .storeError(.LookupFailed))
    guard WTF.FileSystemImpl.makeSafeToUseMemoryMapForPath(path) else {
        return failure
    }
    let fileData = WebKit.NetworkCache.mapFile(path)
    if fileData.isNull() {
        return failure
    }
    let bytes: Span<UInt8> = fileData.span()
    guard let header = ContentRuleListFileHeader(decoding: bytes) else {
        return failure
    }

    let versionMismatch = header.version != API.ContentRuleListStore.CurrentContentRuleListFileVersion
    let fileSizeMismatch = header.fileSize != UInt64(bytes.count)
    let actionsMatchingEverythingValid = API.ContentRuleListStore.actionsMatchingEverythingAreInRange(
        identifier.wtfString,
        fileData,
        header.sections.cxxSections
    )
    if versionMismatch || fileSizeMismatch || !actionsMatchingEverythingValid {
        let sourceFromOldVersion = contentRuleListSource(header, in: bytes)
        if actionsMatchingEverythingValid && !sourceFromOldVersion.isEmpty {
            return .recompile(request: request, identifier: identifier, source: sourceFromOldVersion)
        }
        let error: API.ContentRuleListStore.Error = versionMismatch ? .VersionMismatch : .LookupFailed
        return .ruleList(request: request, result: .storeError(error))
    }

    mappedFile = fileData
    return .ruleList(request: request, result: .mapped(identifier: identifier, sections: header.sections))
}

/// The ContentRuleLists channel's release log.
let contentRuleListsLog = WebKit.LogChannel.ContentRuleLists().releaseLog

private func logCompileFailure(_ reason: String) {
    contentRuleListsLog.error("Content Rule List compiling failed: \(reason, privacy: .public)")
}

/// Writes one compiled section's bytes at the file's position; false when the write fails.
private func writeContentRuleListSection(
    _ section: borrowing WebCore.ContentExtensions.DFABytecodeVector,
    to file: inout WTF.FileSystemImpl.FileHandle
) -> Bool {
    let bytes: Span<UInt8> = section.span()
    return WebKit.fileHandleWrite(&file, bytes).value != nil
}

/// Compiles the rule list, writes it to the file at `finalFilePath` and maps that file into `mappedFile`.
///
/// The file is written beside the final path with an invalid header, which is rewritten once the sections are
/// written, and then moved there. `selectorIsValid` is what the main thread's check gave, nil when the rule list
/// does not allow selectors. Runs on a store's queue.
private func compileAndWriteContentRuleList(
    _ json: consuming WTF.String,
    selectorIsValid: [UInt8]?,
    identifier: ContentRuleListStoreString,
    toFileAt finalFilePath: WTF.String,
    mappedFile: inout WebKit.NetworkCache.Data
) -> ContentRuleListStoreRuleListResult {
    let parts: WebCore.ContentExtensions.CompiledContentRuleListParts
    if let selectorIsValid {
        var selectors = WebCore.ContentExtensions.DFABytecodeVector()
        for isValid in selectorIsValid {
            selectors.append(consuming: isValid)
        }
        parts = WebCore.ContentExtensions.compileCheckedContentRuleList(json, selectors)
    } else {
        parts = WebCore.ContentExtensions.compileContentRuleListWithoutSelectors(json)
    }

    if parts.error.rawValue != 0 {
        logCompileFailure("Compiling failed.")
        return .failed(storeError: 0, compilerError: Int32(parts.error.rawValue))
    }
    let compileFailed = ContentRuleListStoreRuleListResult.storeError(.CompileFailed)

    var temporaryFile = WTF.FileSystemImpl.openTemporaryFileInDirectory(
        WTF.String("ContentRuleList"),
        WTF.FileSystemImpl.parentPath(finalFilePath)
    )
    guard temporaryFile.second.isValid() else {
        logCompileFailure("Opening temporary file failed.")
        return compileFailed
    }

    // This header is rewritten once the sections are written.
    let invalidHeader = [UInt8](repeating: 0xFF, count: ContentRuleListFileHeader.currentVersionSize)
    if WebKit.fileHandleWrite(&temporaryFile.second, invalidHeader.span).value == nil {
        logCompileFailure("Writing header to file failed.")
        return compileFailed
    }

    let sourceSize = 1 + UInt64(parts.source.sizeInBytes())
    let actionsSize = UInt64(parts.actions.size())
    let urlFiltersBytecodeSize = UInt64(parts.urlFilters.size())
    let topURLFiltersBytecodeSize = UInt64(parts.topURLFilters.size())
    let frameURLFiltersBytecodeSize = UInt64(parts.frameURLFilters.size())

    let wroteSections =
        API.ContentRuleListStore.writeSource(&temporaryFile.second, parts.source)
        && writeContentRuleListSection(parts.actions, to: &temporaryFile.second)
        && writeContentRuleListSection(parts.urlFilters, to: &temporaryFile.second)
        && writeContentRuleListSection(parts.topURLFilters, to: &temporaryFile.second)
        && writeContentRuleListSection(parts.frameURLFilters, to: &temporaryFile.second)
    if !wroteSections {
        logCompileFailure("writeDataToFile failed")
        return compileFailed
    }

    if temporaryFile.second.seek(0, .Beginning).value == nil {
        logCompileFailure("seek to file beginning failed")
        return compileFailed
    }

    let header = ContentRuleListFileHeader.encodedCurrentVersion(
        sourceSize: sourceSize,
        actionsSize: actionsSize,
        urlFiltersBytecodeSize: urlFiltersBytecodeSize,
        topURLFiltersBytecodeSize: topURLFiltersBytecodeSize,
        frameURLFiltersBytecodeSize: frameURLFiltersBytecodeSize
    )
    if WebKit.fileHandleWrite(&temporaryFile.second, header.span).value == nil {
        logCompileFailure("writeDataToFile failed")
        return compileFailed
    }

    // Close the file to flush changes to disk.
    temporaryFile.second = WTF.FileSystemImpl.FileHandle()

    // Try and delete any files at the destination instead of overwriting them in case there is already a file
    // there and it is mapped.
    _ = WTF.FileSystemImpl.deleteFile(finalFilePath)

    guard WTF.FileSystemImpl.moveFile(temporaryFile.first, finalFilePath) else {
        logCompileFailure("Moving file failed.")
        return compileFailed
    }
    guard WTF.FileSystemImpl.makeSafeToUseMemoryMapForPath(finalFilePath) else {
        logCompileFailure("makeSafeToUseMemoryMapForPath failed.")
        return compileFailed
    }
    let fileData = WebKit.NetworkCache.mapFile(finalFilePath)
    if fileData.isNull() {
        logCompileFailure("Mapping file failed.")
        return compileFailed
    }

    mappedFile = fileData
    let sections = ContentRuleListFileSectionSizes(
        headerAndSourceSize: UInt64(ContentRuleListFileHeader.currentVersionSize) + sourceSize,
        actionsSize: actionsSize,
        urlFiltersBytecodeSize: urlFiltersBytecodeSize,
        topURLFiltersBytecodeSize: topURLFiltersBytecodeSize,
        frameURLFiltersBytecodeSize: frameURLFiltersBytecodeSize
    )
    return .mapped(identifier: identifier, sections: sections)
}

/// A value a store's queue job takes once, so that its copy is gone before the work that follows the taking.
private final class ContentRuleListStoreOneShot<Value: Sendable>: Sendable {
    private let value: Mutex<Value?>

    init(_ value: Value) {
        self.value = Mutex(value)
    }

    func take() -> Value? {
        value.withLock { value in
            value.take()
        }
    }
}

/// The request a reply completes: a C++ caller's box, parked in a callback holder under its store and request, or a
/// Swift caller's reply closure, parked on the main actor under its request.
private enum ContentRuleListStoreRequest: Sendable {
    case box(owner: UInt64, request: UInt64)
    case closure(UInt64)
}

/// A reply of a store's queue job, left for the main run loop job the job posts.
private enum ContentRuleListStoreReply: Sendable {
    case removed(request: ContentRuleListStoreRequest, error: UInt8)
    case identifiers(request: ContentRuleListStoreRequest, identifiers: [ContentRuleListStoreString])
    case source(request: ContentRuleListStoreRequest, source: ContentRuleListStoreString)
    case ruleList(request: ContentRuleListStoreRequest, result: ContentRuleListStoreRuleListResult)
    /// A lookup found a file it cannot use whose source it read: the request is compiled again from the source.
    case recompile(request: ContentRuleListStoreRequest, identifier: ContentRuleListStoreString, source: ContentRuleListStoreString)
}

/// Why a store operation a Swift caller asked for failed: the value of the store's error or, when `isStoreError` is
/// false, of the compiler's (`ContentExtensionError`), and the error's message.
struct ContentRuleListStoreFailure: Error {
    let value: Int32
    let isStoreError: Bool
    let message: Swift.String

    init(storeError: UInt8, compilerError: Int32) {
        // An imported C++ enum's init(rawValue:) never fails, so 0, the value of no store error, is tested first.
        if storeError != 0, let error = API.ContentRuleListStore.Error(rawValue: storeError) {
            value = Int32(storeError)
            isStoreError = true
            message = Self.message(error)
        } else {
            value = compilerError
            isStoreError = false
            let error = WebCore.ContentExtensions.ContentExtensionError(rawValue: compilerError) ?? .JSONInvalid
            message = WebCore.ContentExtensions.contentExtensionErrorMessage(error).description
        }
    }

    /// The store error's message, as its `std::error_category` gives it in APIContentRuleListStore.cpp; a
    /// `std::error_code` imports as an unsafe type, so Swift spells the four messages rather than asking it.
    private static func message(_ error: API.ContentRuleListStore.Error) -> Swift.String {
        switch error {
        case .LookupFailed:
            "Unspecified error during lookup."
        case .VersionMismatch:
            "Version of file does not match version of interpreter."
        case .CompileFailed:
            "Unspecified error during compile."
        case .RemoveFailed:
            "Unspecified error during remove."
        @unknown default:
            ""
        }
    }
}

/// A Swift caller's reply closure, called once on the main actor.
private enum ContentRuleListStoreReplyClosure {
    case removed(@MainActor (ContentRuleListStoreFailure?) -> Void)
    case identifiers(@MainActor ([ContentRuleListStoreString]) -> Void)
    case source(@MainActor (ContentRuleListStoreString) -> Void)
    case ruleList(@MainActor (Result<API.ContentRuleList, ContentRuleListStoreFailure>) -> Void)
}

/// The reply closures of requests waiting for a store's queue, by request.
@MainActor
private var contentRuleListStoreReplyClosures: [UInt64: ContentRuleListStoreReplyClosure] = [:]
@MainActor
private var lastContentRuleListStoreClosureRequest: UInt64 = 0

/// The replies posted to the main run loop and not yet taken, by token: written on a store's queue, taken on main.
private let contentRuleListStoreReplies = Mutex<[UInt64: ContentRuleListStoreReply]>([:])
private let lastContentRuleListStoreReplyToken = Atomic<UInt64>(0)

/// A store path's serial queue: a DispatchQueue, or under Embedded Swift, which has no Dispatch overlay, a WTF WorkQueue
/// (ContentRuleListStore::makeQueue()).
#if hasFeature(Embedded)
private typealias ContentRuleListStoreQueue = WebKit.NetworkCache.NetworkCacheQueue
#else
private typealias ContentRuleListStoreQueue = DispatchQueue
#endif

/// The queue of each store path, by the path's code units, and the number of stores of the path.
@MainActor
private var contentRuleListStoreQueues: [[UInt16]: (queue: ContentRuleListStoreQueue, storeCount: Int)] = [:]

/// The store of each reply in flight, by token, which the reply releases after completing its request.
@MainActor
private var contentRuleListStoresAwaitingReply: [UInt64: API.ContentRuleListStore] = [:]

extension API.ContentRuleListStore {
    @cxx
    @implementation
    @MainActor
    func removeContentRuleListFile(_ filePath: WTF.String, _ callbackBox: API.ContentRuleListStore.ErrorCallbackBox) {
        let owner = swiftKey()
        let request = ContentRuleListStoreErrorCallbackHolder.shared.park(callbackBox, owner: owner)
        remove(atPath: filePath, request: .box(owner: owner, request: request))
    }

    @MainActor
    private func remove(atPath filePath: WTF.String, request: ContentRuleListStoreRequest) {
        let path = ContentRuleListStoreString(filePath)
        onStoreQueue { _ in
            let error = WTF.FileSystemImpl.deleteFile(path.wtfString) ? 0 : API.ContentRuleListStore.Error.RemoveFailed.rawValue
            return .removed(request: request, error: error)
        }
    }

    @cxx
    @implementation
    @MainActor
    func getAvailableContentRuleListIdentifiers(_ callbackBox: API.ContentRuleListStore.IdentifiersCallbackBox) {
        let owner = swiftKey()
        let request = ContentRuleListStoreIdentifiersCallbackHolder.shared.park(callbackBox, owner: owner)
        getAvailableIdentifiers(request: .box(owner: owner, request: request))
    }

    @MainActor
    private func getAvailableIdentifiers(request: ContentRuleListStoreRequest) {
        let storePath = ContentRuleListStoreString(m_storePath)
        onStoreQueue { _ in
            let fileNames = WTF.FileSystemImpl.listDirectory(storePath.wtfString)
            var identifiers: [ContentRuleListStoreString] = []
            for index in 0..<fileNames.size() {
                if let encodedIdentifier = ContentRuleListStoreString(fileNames[index]).dropping(asciiPrefix: constructedPathPrefix) {
                    identifiers.append(ContentRuleListStoreString(WTF.FileSystemImpl.decodeFromFilename(encodedIdentifier.wtfString)))
                }
            }
            return .identifiers(request: request, identifiers: identifiers)
        }
    }

    @cxx
    @implementation
    @MainActor
    func getContentRuleListSource(_ filePath: WTF.String, _ callbackBox: API.ContentRuleListStore.SourceCallbackBox) {
        let owner = swiftKey()
        let request = ContentRuleListStoreSourceCallbackHolder.shared.park(callbackBox, owner: owner)
        getSource(atPath: filePath, request: .box(owner: owner, request: request))
    }

    @MainActor
    private func getSource(atPath filePath: WTF.String, request: ContentRuleListStoreRequest) {
        let path = ContentRuleListStoreString(filePath)
        onStoreQueue { _ in
            .source(request: request, source: contentRuleListSource(atPath: path.wtfString))
        }
    }

    @cxx
    @implementation
    @MainActor
    func lookupContentRuleListFile(
        _ filePath: WTF.String,
        _ identifier: WTF.String,
        _ callbackBox: API.ContentRuleListStore.RuleListCallbackBox
    ) {
        let owner = swiftKey()
        let request = ContentRuleListStoreRuleListCallbackHolder.shared.park(callbackBox, owner: owner)
        lookUp(atPath: filePath, identifier: identifier, request: .box(owner: owner, request: request))
    }

    @MainActor
    private func lookUp(atPath filePath: WTF.String, identifier: WTF.String, request: ContentRuleListStoreRequest) {
        let path = ContentRuleListStoreString(filePath)
        let identifier = ContentRuleListStoreString(identifier)
        onStoreQueue { mappedFile in
            lookUpContentRuleList(
                atPath: path.wtfString,
                identifier: identifier,
                request: request,
                mappedFile: &mappedFile
            )
        }
    }

    @cxx
    @implementation
    @MainActor
    func compileContentRuleListFile(
        _ filePath: WTF.String,
        _ identifier: WTF.String,
        _ json: WTF.String,
        _ cssSelectorsAllowed: WebCore.ContentExtensions.CSSSelectorsAllowed,
        _ selectorIsValid: WebCore.ContentExtensions.DFABytecodeVector,
        _ callbackBox: API.ContentRuleListStore.RuleListCallbackBox
    ) {
        let owner = swiftKey()
        let request = ContentRuleListStoreRuleListCallbackHolder.shared.park(callbackBox, owner: owner)
        compile(
            toFileAt: filePath,
            identifier: ContentRuleListStoreString(identifier),
            json: ContentRuleListStoreString(json),
            selectorIsValid: cssSelectorsAllowed == .Yes ? Self.bytes(of: selectorIsValid) : nil,
            request: .box(owner: owner, request: request)
        )
    }

    /// Compiles the rule list on the store's queue and completes `request` with it.
    @MainActor
    private func compile(
        toFileAt filePath: WTF.String,
        identifier: ContentRuleListStoreString,
        json: ContentRuleListStoreString,
        selectorIsValid: [UInt8]?,
        request: ContentRuleListStoreRequest
    ) {
        let path = ContentRuleListStoreString(filePath)
        // Taken by the job, so that its copy of the rule list is gone before the compile starts.
        let source = ContentRuleListStoreOneShot(json)
        onStoreQueue { mappedFile in
            let json = source.take()?.wtfString ?? WTF.String()
            let result = compileAndWriteContentRuleList(
                json,
                selectorIsValid: selectorIsValid,
                identifier: identifier,
                toFileAt: path.wtfString,
                mappedFile: &mappedFile
            )
            return .ruleList(request: request, result: result)
        }
    }

    /// Compiles the source a lookup found again, at the file of its identifier, with selectors allowed.
    ///
    /// The lookup's request stays parked until the compile completes it.
    @MainActor
    private func recompile(
        _ identifier: ContentRuleListStoreString,
        source: ContentRuleListStoreString,
        request: ContentRuleListStoreRequest
    ) {
        compileCheckingSelectors(
            toFileAt: filePathForIdentifier(identifier.wtfString),
            identifier: identifier,
            json: source,
            request: request
        )
    }

    /// Checks the rule list's selectors on the main thread, then compiles it, or completes `request` with the
    /// check's error.
    @MainActor
    private func compileCheckingSelectors(
        toFileAt filePath: WTF.String,
        identifier: ContentRuleListStoreString,
        json: ContentRuleListStoreString,
        request: ContentRuleListStoreRequest
    ) {
        let checked = API.ContentRuleListStore.checkRuleList(json.wtfString)
        if checked.error.rawValue != 0 {
            Self.complete(
                request,
                result: .failed(storeError: 0, compilerError: Int32(checked.error.rawValue)),
                mappedFile: WebKit.NetworkCache.Data()
            )
            return
        }
        compile(
            toFileAt: filePath,
            identifier: identifier,
            json: json,
            selectorIsValid: Self.bytes(of: checked.selectorIsValid),
            request: request
        )
    }

    private static func bytes(of vector: borrowing WebCore.ContentExtensions.DFABytecodeVector) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(vector.size())
        for index in 0..<vector.size() {
            bytes.append(vector[index])
        }
        return bytes
    }

    @cxx
    @implementation
    @MainActor
    static func retainQueueForStorePath(_ path: WTF.String) {
        let key = ContentRuleListStoreString(path).codeUnits
        if let entry = contentRuleListStoreQueues[key] {
            contentRuleListStoreQueues[key] = (entry.queue, entry.storeCount + 1)
            return
        }
        // Serial, at the default QoS, with an autorelease pool around each job, as the C++'s WTF WorkQueue is.
        #if hasFeature(Embedded)
        let queue = makeQueue().get()
        #else
        let queue = DispatchQueue(label: "ContentRuleListStore Queue", qos: .default, autoreleaseFrequency: .workItem)
        #endif
        contentRuleListStoreQueues[key] = (queue, 1)
    }

    @cxx
    @implementation
    @MainActor
    static func releaseQueueForStorePath(_ path: WTF.String) {
        let key = ContentRuleListStoreString(path).codeUnits
        guard let entry = contentRuleListStoreQueues[key] else {
            preconditionFailure("A store path's queue is released only by a store that retained it")
        }
        if entry.storeCount == 1 {
            contentRuleListStoreQueues[key] = nil
        } else {
            contentRuleListStoreQueues[key] = (entry.queue, entry.storeCount - 1)
        }
    }

    @cxx
    @implementation
    @MainActor
    static func reply(_ token: UInt64, _ mappedFile: WebKit.NetworkCache.Data) {
        guard let store = contentRuleListStoresAwaitingReply.removeValue(forKey: token), let reply = takeReply(token)
        else {
            return
        }
        withExtendedLifetime(store) {
            switch reply {
            case .removed(let request, let error):
                complete(request, error: error)
            case .identifiers(let request, let identifiers):
                complete(request, identifiers: identifiers)
            case .source(let request, let source):
                complete(request, source: source)
            case .ruleList(let request, let result):
                complete(request, result: result, mappedFile: mappedFile)
            case .recompile(let request, let identifier, let source):
                store.recompile(identifier, source: source, request: request)
            }
        }
    }

    @MainActor
    private static func takeReplyClosure(_ request: UInt64) -> ContentRuleListStoreReplyClosure? {
        contentRuleListStoreReplyClosures.removeValue(forKey: request)
    }

    @MainActor
    private static func complete(_ request: ContentRuleListStoreRequest, error: UInt8) {
        switch request {
        case .box(let owner, let request):
            ContentRuleListStoreErrorCallbackHolder.shared.complete(owner: owner, request: request, error: error)
        case .closure(let request):
            guard case .removed(let completion) = takeReplyClosure(request) else {
                return
            }
            completion(error == 0 ? nil : ContentRuleListStoreFailure(storeError: error, compilerError: 0))
        }
    }

    @MainActor
    private static func complete(_ request: ContentRuleListStoreRequest, identifiers: [ContentRuleListStoreString]) {
        switch request {
        case .box(let owner, let request):
            ContentRuleListStoreIdentifiersCallbackHolder.shared.complete(owner: owner, request: request, identifiers: identifiers)
        case .closure(let request):
            guard case .identifiers(let completion) = takeReplyClosure(request) else {
                return
            }
            completion(identifiers)
        }
    }

    @MainActor
    private static func complete(_ request: ContentRuleListStoreRequest, source: ContentRuleListStoreString) {
        switch request {
        case .box(let owner, let request):
            ContentRuleListStoreSourceCallbackHolder.shared.complete(owner: owner, request: request, source: source)
        case .closure(let request):
            guard case .source(let completion) = takeReplyClosure(request) else {
                return
            }
            completion(source)
        }
    }

    @MainActor
    private static func complete(
        _ request: ContentRuleListStoreRequest,
        result: ContentRuleListStoreRuleListResult,
        mappedFile: WebKit.NetworkCache.Data
    ) {
        switch request {
        case .box(let owner, let request):
            ContentRuleListStoreRuleListCallbackHolder.shared.complete(
                owner: owner,
                request: request,
                result: result,
                mappedFile: mappedFile
            )
        case .closure(let request):
            guard case .ruleList(let completion) = takeReplyClosure(request) else {
                return
            }
            switch result {
            case .failed(let storeError, let compilerError):
                completion(.failure(ContentRuleListStoreFailure(storeError: storeError, compilerError: compilerError)))
            case .mapped(let identifier, let sections):
                completion(.success(createExtension(identifier.wtfString, mappedFile, sections.cxxSections).ptr()))
            }
        }
    }

    // FIXME: Move this queue's work to an actor when an actor can take a DispatchQueue as its executor without unsafe
    // code (UnownedSerialExecutor is unsafe).
    /// Runs `body` on the store's queue, after every job queued before it, and posts its reply to the main run loop.
    @MainActor
    private func onStoreQueue(_ body: @escaping @Sendable (inout WebKit.NetworkCache.Data) -> ContentRuleListStoreReply) {
        let token = lastContentRuleListStoreReplyToken.wrappingAdd(1, ordering: .relaxed).newValue
        contentRuleListStoresAwaitingReply[token] = self
        guard let queue = contentRuleListStoreQueues[ContentRuleListStoreString(m_storePath).codeUnits]?.queue else {
            preconditionFailure("A store keeps its path's queue until it is destroyed")
        }
        // Sends only the token and body, which are Sendable.
        #if hasFeature(Embedded)
        queue.dispatch(
            consuming: .init(sendable: {
                Self.runOnStoreQueue(token, body)
            })
        )
        #else
        queue.async {
            Self.runOnStoreQueue(token, body)
        }
        #endif
    }

    private nonisolated static func runOnStoreQueue(
        _ token: UInt64,
        _ body: @Sendable (inout WebKit.NetworkCache.Data) -> ContentRuleListStoreReply
    ) {
        var mappedFile = WebKit.NetworkCache.Data()
        let reply = body(&mappedFile)
        contentRuleListStoreReplies.withLock { replies in
            replies[token] = reply
        }
        // NetworkCache::Data holds its bytes through a dispatch_data_t, whose retain and release are atomic, and neither
        // this job's copy, released here, nor the one released on the main thread changes them.
        dispatchOnMainRunLoopForReply(token, mappedFile)
    }

    private nonisolated static func takeReply(_ token: UInt64) -> ContentRuleListStoreReply? {
        contentRuleListStoreReplies.withLock { replies in
            replies.removeValue(forKey: token)
        }
    }
}

// MARK: Swift callers

/// The store's operations for Swift callers, which take a reply closure the store calls once on the main actor.
extension API.ContentRuleListStore {
    @MainActor
    private static func park(_ closure: ContentRuleListStoreReplyClosure) -> ContentRuleListStoreRequest {
        lastContentRuleListStoreClosureRequest += 1
        contentRuleListStoreReplyClosures[lastContentRuleListStoreClosureRequest] = closure
        return .closure(lastContentRuleListStoreClosureRequest)
    }

    /// Compiles `json`, whose selectors are allowed, into the file of `identifier`.
    @MainActor
    func compileContentRuleList(
        identifier: WTF.String,
        json: WTF.String,
        completion: @escaping @MainActor (Result<API.ContentRuleList, ContentRuleListStoreFailure>) -> Void
    ) {
        compileCheckingSelectors(
            toFileAt: filePathForIdentifier(identifier),
            identifier: ContentRuleListStoreString(identifier),
            json: ContentRuleListStoreString(json),
            request: Self.park(.ruleList(completion))
        )
    }

    @MainActor
    func lookupContentRuleList(
        identifier: WTF.String,
        completion: @escaping @MainActor (Result<API.ContentRuleList, ContentRuleListStoreFailure>) -> Void
    ) {
        lookUp(atPath: filePathForIdentifier(identifier), identifier: identifier, request: Self.park(.ruleList(completion)))
    }

    @MainActor
    func removeContentRuleList(identifier: WTF.String, completion: @escaping @MainActor (ContentRuleListStoreFailure?) -> Void) {
        remove(atPath: filePathForIdentifier(identifier), request: Self.park(.removed(completion)))
    }

    @MainActor
    func getAvailableContentRuleListIdentifiers(completion: @escaping @MainActor ([ContentRuleListStoreString]) -> Void) {
        getAvailableIdentifiers(request: Self.park(.identifiers(completion)))
    }

    @MainActor
    func getContentRuleListSource(identifier: WTF.String, completion: @escaping @MainActor (ContentRuleListStoreString) -> Void) {
        getSource(atPath: filePathForIdentifier(identifier), request: Self.park(.source(completion)))
    }
}
