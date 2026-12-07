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

/// The header the testing members read and write: a 72-byte header, padding included, rather than the packed header
/// the store encodes: the version at 0, the five section sizes at 8 to 40, the unused 32 bits at 48 and the two unused
/// 64-bit fields at 56 and 64.
private enum ContentRuleListInMemoryHeaderForTesting {
    static let size = 72

    static func bytes(version: UInt32, sectionSizes: [UInt64]) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: size)
        for index in 0..<4 {
            bytes[index] = UInt8(truncatingIfNeeded: version >> (8 * index))
        }
        for (field, value) in sectionSizes.enumerated() {
            for index in 0..<8 {
                bytes[8 + 8 * field + index] = UInt8(truncatingIfNeeded: value >> (8 * index))
            }
        }
        return bytes
    }
}

extension API.ContentRuleListStore {
    /// Sets the version of the identifier's file to one less than the current version.
    ///
    /// Reads the in-memory header's 72 bytes and writes them back with the version replaced, so only the version's
    /// bytes change, and nothing changes when the file is shorter than that.
    @cxx
    @implementation
    func invalidateContentRuleListVersion(_ identifier: WTF.String) {
        var fileHandle = WTF.FileSystemImpl.openFile(filePathForIdentifier(identifier), .ReadWrite)
        guard fileHandle.isValid() else {
            return
        }
        guard let size = fileHandle.size().value, size >= UInt64(ContentRuleListInMemoryHeaderForTesting.size) else {
            return
        }
        let version = Self.CurrentContentRuleListFileVersion - 1
        let versionBytes = (0..<4).map { UInt8(truncatingIfNeeded: version >> (8 * $0)) }
        guard fileHandle.seek(0, .Beginning).value != nil else {
            return
        }
        _ = WebKit.fileHandleWrite(&fileHandle, versionBytes.span)
    }

    /// Overwrites the start of the identifier's file with a header of random section sizes, of the previous version
    /// or, with `usingCurrentVersion`, of the current one.
    @cxx
    @implementation
    func corruptContentRuleListHeader(_ identifier: WTF.String, _ usingCurrentVersion: Bool) {
        var fileHandle = WTF.FileSystemImpl.openFile(filePathForIdentifier(identifier), .ReadWrite)
        guard fileHandle.isValid() else {
            return
        }
        let version = usingCurrentVersion ? Self.CurrentContentRuleListFileVersion : Self.CurrentContentRuleListFileVersion - 1
        let sectionSizes = (0..<5).map { _ in UInt64.random(in: .min ... .max) }
        let header = ContentRuleListInMemoryHeaderForTesting.bytes(version: version, sectionSizes: sectionSizes)
        _ = WebKit.fileHandleWrite(&fileHandle, header.span)
    }

    /// Overwrites the location of the first action of the identifier's URL filters with 0xFFFFFF, so the action
    /// matching everything is out of the actions' range.
    @cxx
    @implementation
    func corruptContentRuleListActionsMatchingEverything(_ identifier: WTF.String) {
        let path = filePathForIdentifier(identifier)
        guard WTF.FileSystemImpl.makeSafeToUseMemoryMapForPath(path) else {
            return
        }
        let fileData = WebKit.NetworkCache.mapFile(path)
        if fileData.isNull() {
            return
        }
        let bytes: Span<UInt8> = fileData.span()
        guard let header = ContentRuleListFileHeader(decoding: bytes) else {
            return
        }

        var fileHandle = WTF.FileSystemImpl.openFile(path, .ReadWrite)
        guard fileHandle.isValid() else {
            return
        }

        // The URL filters follow the actions; their first instruction follows the DFA's header, and its action
        // location follows the instruction's byte. The sums wrap.
        let urlFiltersOffset = header.sections.headerAndSourceSize &+ header.actionsSize
        let urlFilterLocationOffset = urlFiltersOffset &+ UInt64(MemoryLayout<WebCore.ContentExtensions.DFAHeader>.size) &+ 1
        guard fileHandle.seek(Int64(bitPattern: urlFilterLocationOffset), .Beginning).value != nil else {
            return
        }

        // FIXME: we should check data[dfaFirstInstructionOffset] & DFABytecodeActionSizeMask) to decide how many bytes
        let values: [UInt8] = [0xFF, 0xFF, 0xFF]
        _ = WebKit.fileHandleWrite(&fileHandle, values.span)
    }

    /// Overwrites the identifier's header with 0xFF bytes.
    @cxx
    @implementation
    func invalidateContentRuleListHeader(_ identifier: WTF.String) {
        var fileHandle = WTF.FileSystemImpl.openFile(filePathForIdentifier(identifier), .ReadWrite)
        guard fileHandle.isValid() else {
            return
        }
        let invalidHeader = [UInt8](repeating: 0xFF, count: ContentRuleListFileHeader.currentVersionSize)
        _ = WebKit.fileHandleWrite(&fileHandle, invalidHeader.span)
    }
}
