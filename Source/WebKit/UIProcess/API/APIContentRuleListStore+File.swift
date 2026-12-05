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

internal import WebCore_Private
internal import WebCore_Private.Core.ContentExtensionsSwiftTypes
internal import WebKit_Internal
internal import wtf

#if canImport(os)
import Foundation
import os
#endif

/// Where a rule list file's sections are, as `API::ContentRuleListFileSections` gives them.
struct ContentRuleListFileSectionSizes: Sendable {
    let headerAndSourceSize: UInt64
    let actionsSize: UInt64
    let urlFiltersBytecodeSize: UInt64
    let topURLFiltersBytecodeSize: UInt64
    let frameURLFiltersBytecodeSize: UInt64

    var cxxSections: API.ContentRuleListFileSections {
        API.ContentRuleListFileSections(
            headerAndSourceSize: headerAndSourceSize,
            actionsSize: actionsSize,
            urlFiltersBytecodeSize: urlFiltersBytecodeSize,
            topURLFiltersBytecodeSize: topURLFiltersBytecodeSize,
            frameURLFiltersBytecodeSize: frameURLFiltersBytecodeSize
        )
    }
}

/// A rule list file's header.
///
/// The fields are packed and little-endian, as WTF::Persistence::Encoder wrote them; the last two exist only from
/// version 12. The unused fields are not kept.
struct ContentRuleListFileHeader {
    static let currentVersionSize = 2 * 4 + 7 * 8

    /// The header of the current version for sections of these sizes.
    ///
    /// The unused fields are 0.
    static func encodedCurrentVersion(
        sourceSize: UInt64,
        actionsSize: UInt64,
        urlFiltersBytecodeSize: UInt64,
        topURLFiltersBytecodeSize: UInt64,
        frameURLFiltersBytecodeSize: UInt64
    ) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(currentVersionSize)
        appendLittleEndian(UInt64(API.ContentRuleListStore.CurrentContentRuleListFileVersion), size: 4, to: &bytes)
        for field in [sourceSize, actionsSize, urlFiltersBytecodeSize, topURLFiltersBytecodeSize, frameURLFiltersBytecodeSize] {
            appendLittleEndian(field, size: 8, to: &bytes)
        }
        appendLittleEndian(0, size: 4, to: &bytes)
        appendLittleEndian(0, size: 8, to: &bytes)
        appendLittleEndian(0, size: 8, to: &bytes)
        return bytes
    }

    private static func appendLittleEndian(_ value: UInt64, size: Int, to bytes: inout [UInt8]) {
        for index in 0..<size {
            bytes.append(UInt8(truncatingIfNeeded: value >> (8 * index)))
        }
    }

    let version: UInt32
    let sourceSize: UInt64
    let actionsSize: UInt64
    let urlFiltersBytecodeSize: UInt64
    let topURLFiltersBytecodeSize: UInt64
    let frameURLFiltersBytecodeSize: UInt64

    /// The header at the start of `bytes`, or nil when they are too short for its version.
    init?(decoding bytes: Span<UInt8>) {
        guard bytes.count >= 4 else {
            return nil
        }
        let version = UInt32(Self.littleEndianInteger(bytes, at: 0, size: 4))
        guard bytes.count >= Self.size(ofVersion: version) else {
            return nil
        }
        self.version = version
        sourceSize = Self.littleEndianInteger(bytes, at: 4, size: 8)
        actionsSize = Self.littleEndianInteger(bytes, at: 12, size: 8)
        urlFiltersBytecodeSize = Self.littleEndianInteger(bytes, at: 20, size: 8)
        topURLFiltersBytecodeSize = Self.littleEndianInteger(bytes, at: 28, size: 8)
        frameURLFiltersBytecodeSize = Self.littleEndianInteger(bytes, at: 36, size: 8)
    }

    /// The size of the header on disk, which is smaller before version 12.
    var size: Int {
        Self.size(ofVersion: version)
    }

    /// The size of the file the header describes; the sum wraps.
    var fileSize: UInt64 {
        UInt64(size) &+ sourceSize &+ actionsSize &+ urlFiltersBytecodeSize &+ topURLFiltersBytecodeSize
            &+ frameURLFiltersBytecodeSize
    }

    var sections: ContentRuleListFileSectionSizes {
        ContentRuleListFileSectionSizes(
            headerAndSourceSize: UInt64(size) &+ sourceSize,
            actionsSize: actionsSize,
            urlFiltersBytecodeSize: urlFiltersBytecodeSize,
            topURLFiltersBytecodeSize: topURLFiltersBytecodeSize,
            frameURLFiltersBytecodeSize: frameURLFiltersBytecodeSize
        )
    }

    private static func size(ofVersion version: UInt32) -> Int {
        version < 12 ? 2 * 4 + 5 * 8 : currentVersionSize
    }

    private static func littleEndianInteger(_ bytes: Span<UInt8>, at offset: Int, size: Int) -> UInt64 {
        var value: UInt64 = 0
        for index in (offset..<offset + size).reversed() {
            value = value << 8 | UInt64(bytes[index])
        }
        return value
    }
}

/// Why a rule list file's source could not be read, with the line WTFLogAlways printed for it.
private enum ContentRuleListSourceRecoveryFailure: String {
    case invalidVersion = "Version is invalid."
    case versionTooOld = "Version is too old to recover the original JSON source from disk."
    case noSourceSize = "No source size specified; cannot retrieve content."
    case sourceSizeOverflows = "Source size is invalid and would overflow."
    case dataTooSmall = "Data size is smaller than the header and source size; data is invalid."
    case oddUTF16Length = "Length is not a multiple of char16_t size; data is corrupted."
}

#if canImport(os)
// WTFLogAlways writes to the Generic log; the store's other lines go to the ContentRuleLists channel.
private let genericLog = os.Logger(subsystem: "com.apple.WebKit", category: "Generic")
#endif

/// Logs the failure as WTFLogAlways logs a format with no arguments.
///
/// With os_log, the line goes on the WebKit subsystem's Generic log at the default level, public, then on standard
/// error, each with a trailing newline. `API.ContentRuleListStore.logAlways` passes the line to os_log as an argument,
/// which is private, so it is used only where WTFLogAlways writes to standard error alone.
private func log(_ failure: ContentRuleListSourceRecoveryFailure) {
    let line = "Content Rule List source recovery failed: \(failure.rawValue)"
    #if canImport(os)
    genericLog.log("\(line + "\n", privacy: .public)")
    FileHandle.standardError.write(Foundation.Data((line + "\n").utf8))
    #else
    API.ContentRuleListStore.logAlways(WTF.String(line))
    #endif
}

/// The JSON source kept in a mapped rule list file, or null when the file holds none.
///
/// Runs on a store's queue.
func contentRuleListSource(_ header: ContentRuleListFileHeader, in bytes: Span<UInt8>) -> ContentRuleListStoreString {
    if header.version == UInt32.max {
        log(.invalidVersion)
        return .null
    }
    if header.version < 9 {
        log(.versionTooOld)
        return .null
    }
    let sourceSize = header.sourceSize
    if sourceSize == 0 || sourceSize == UInt64.max {
        log(.noSourceSize)
        return .null
    }
    let headerSize = UInt64(header.size)
    if headerSize > UInt64.max - sourceSize {
        log(.sourceSizeOverflows)
        return .null
    }
    if UInt64(bytes.count) < headerSize + sourceSize {
        log(.dataTooSmall)
        return .null
    }

    let start = Int(headerSize) + 1
    let length = Int(sourceSize) - 1
    if bytes[Int(headerSize)] != 0 {
        return .latin1((start..<start + length).map { bytes[$0] })
    }
    if !length.isMultiple(of: 2) {
        assertionFailure("A 16-bit source has an odd number of bytes")
        log(.oddUTF16Length)
        return .null
    }
    return .utf16((0..<length / 2).map { UInt16(bytes[start + 2 * $0]) | UInt16(bytes[start + 2 * $0 + 1]) << 8 })
}

/// The source of the rule list file at `path`, or null when it cannot be mapped or holds none.
///
/// Runs on a store's queue.
func contentRuleListSource(atPath path: WTF.String) -> ContentRuleListStoreString {
    guard WTF.FileSystemImpl.makeSafeToUseMemoryMapForPath(path) else {
        return .null
    }
    let fileData = WebKit.NetworkCache.mapFile(path)
    if fileData.isNull() {
        return .null
    }
    let bytes: Span<UInt8> = fileData.span()
    guard let header = ContentRuleListFileHeader(decoding: bytes) else {
        return .null
    }
    return contentRuleListSource(header, in: bytes)
}

extension API.ContentRuleListStore {
    /// Whether every action the URL filters' first DFA matches for every URL is inside the actions section.
    ///
    /// The offsets wrap (&+), so a corrupted header's section sizes cannot trap the sums; an end that wraps below its
    /// offset is out of range, as the Range of the two would trap.
    @cxx
    @implementation
    static func actionsMatchingEverythingAreInRange(
        _ identifier: WTF.String,
        _ fileData: WebKit.NetworkCache.Data,
        _ sections: API.ContentRuleListFileSections
    ) -> Bool {
        let urlFiltersOffset = sections.headerAndSourceSize &+ sections.actionsSize
        if sections.urlFiltersBytecodeSize == 0 {
            return true
        }
        let urlFiltersEnd = urlFiltersOffset &+ sections.urlFiltersBytecodeSize
        if urlFiltersEnd < urlFiltersOffset || urlFiltersEnd > UInt64(fileData.size()) {
            return false
        }

        // FIXME: Span the parameter itself when a Span of an @cxx parameter does not escape its scope; a local copy
        // shares its buffer.
        let data = fileData
        let bytes: Span<UInt8> = data.span()
        let urlFilters = bytes.extracting(Int(urlFiltersOffset)..<Int(urlFiltersEnd))
        // One bulk copy of the URL filters.
        // FIXME: Drop the isEmpty check when an empty Span converts to a std::span without trapping.
        var urlFiltersBytecode = WebCore.ContentExtensions.DFABytecodeSink()
        if !urlFilters.isEmpty {
            urlFiltersBytecode.add(urlFilters)
        }
        let universalActions = WebCore.ContentExtensions.actionsMatchingEverythingForURLFilters(urlFiltersBytecode.take())
        for index in 0..<universalActions.size() {
            guard universalActions[index] < sections.actionsSize else {
                contentRuleListsLog.debug(
                    "Universal action has location outside range of serialized actions. The compiled extension may be corrupted: \(identifier.description)"
                )
                return false
            }
        }
        return true
    }
}
