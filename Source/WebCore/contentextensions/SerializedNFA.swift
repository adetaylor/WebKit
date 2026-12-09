// Copyright (C) 2020 Apple Inc. All rights reserved.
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

internal import WebCore_Private.Core.ContentExtensionsSwiftTypes
internal import wtf

/// An NFA written to a temporary file and mapped back, so its pages can be paged out while the DFA is built.
///
/// The file is created, written, mapped and deleted with WTF's calls, then closed and deleted; any failure is the
/// compiler's ErrorWritingSerializedNFA.
struct SerializedNFA: ~Copyable {
    private static let nodeSize = 24
    private static let transitionSize = 12
    /// An image up to this size is also read from the bytes just written, which are what the mapping holds.
    private static let bufferedImageLimit = 1 << 16

    /// The mapping, which the NFA's pages are read from when the image is larger than the buffer.
    private let mapping: WebCore.ContentExtensions.SerializedNFAMapping
    /// The image when it is read from the buffer, else empty; its storage is the caller's, for the next NFA's image.
    private let bufferedImage: ByteVector
    private let transitionsOffset: Int
    private let targetsOffset: Int
    private let epsilonTransitionsTargetsOffset: Int
    private let actionsOffset: Int
    let nodeCount: Int

    /// Returns nil when the temporary file cannot be created, written or mapped. A buffered image is built in
    /// `imageBuffer`'s storage, which `takeImageBuffer()` gives back.
    init?(_ nfa: consuming NFA, folder: inout TemporaryNFAFolder, imageBuffer: inout ByteVector) {
        let imageSize =
            nfa.nodeCount * Self.nodeSize + nfa.transitionCount * Self.transitionSize
            + (nfa.targets.count + nfa.epsilonTransitionsTargets.count) * MemoryLayout<UInt32>.size
            + nfa.actions.count * MemoryLayout<UInt64>.size
        // An image the buffer keeps is also built in it, at its size, to be read from; every image is written from the
        // NFA's arrays, so no buffer of a larger image is allocated and freed.
        var spareBytes = ByteVector()
        swap(&spareBytes, &imageBuffer)
        var image = ImageWriter(reusing: consume spareBytes, size: imageSize <= Self.bufferedImageLimit ? imageSize : 0)
        if imageSize <= Self.bufferedImageLimit {
            Self.writeImage(of: nfa, to: &image)
        }

        // The mapping is never put in an Optional: destroying an Optional of an imported C++ class makes the
        // Optional's metadata at run time, on its first use.
        // FIXME: Return the mapping in an Optional when Swift destroys one without making its metadata.
        var mapped = Self.nullMapping()
        let created = folder.withNewFile { path, handle in mapped = Self.writeAndMap(nfa, path: path, handle: &handle) }
        guard created, !mapped.isNull() else {
            return nil
        }
        // A file shortened since it was written traps here.
        let mappedBytes: Span<UInt8> = mapped.span()
        precondition(mappedBytes.count == imageSize)

        mapping = mapped
        bufferedImage = image.take()
        nodeCount = nfa.nodeCount
        transitionsOffset = nodeCount * Self.nodeSize
        targetsOffset = transitionsOffset + nfa.transitionCount * Self.transitionSize
        epsilonTransitionsTargetsOffset = targetsOffset + nfa.targets.count * MemoryLayout<UInt32>.size
        actionsOffset = epsilonTransitionsTargetsOffset + nfa.epsilonTransitionsTargets.count * MemoryLayout<UInt32>.size
    }

    /// Writes the image to the new file and maps it, then closes and deletes the file; a null mapping when a write or
    /// the map fails.
    private static func writeAndMap(
        _ nfa: borrowing NFA,
        path: WTF.String,
        handle: inout WTF.FileSystemImpl.FileHandle
    ) -> WebCore.ContentExtensions.SerializedNFAMapping {
        // Each array is written from the NFA's own storage: its records are words in the image's order, and their
        // bytes in memory are the image's on the little-endian machines this is built for.
        let wroteSuccessfully =
            write(nfa.nodeWords.span, to: &handle) && write(nfa.transitionWords.span, to: &handle)
            && write(nfa.targets.span, to: &handle) && write(nfa.epsilonTransitionsTargets.span, to: &handle)
            && (nfa.actions.span.isEmpty || WebCore.ContentExtensions.writeSerializedNFAActions(&handle, nfa.actions.span))
        guard wroteSuccessfully else {
            handle = WTF.FileSystemImpl.FileHandle()
            _ = WTF.FileSystemImpl.deleteFile(path)
            return nullMapping()
        }
        // The open descriptor is mapped, so the mapping is of the file just written and nothing opens it again.
        let mapped = WebCore.ContentExtensions.SerializedNFAMapping(&handle)
        handle = WTF.FileSystemImpl.FileHandle()
        _ = WTF.FileSystemImpl.deleteFile(path)
        return mapped
    }

    /// A null mapping: FileHandle::map of a handle that holds no file returns before any system call.
    private static func nullMapping() -> WebCore.ContentExtensions.SerializedNFAMapping {
        var noFile = WTF.FileSystemImpl.FileHandle()
        return WebCore.ContentExtensions.SerializedNFAMapping(&noFile)
    }

    /// Writes one array of words to the file; an empty one writes nothing.
    private static func write(_ words: Span<UInt32>, to handle: inout WTF.FileSystemImpl.FileHandle) -> Bool {
        words.isEmpty || WebCore.ContentExtensions.writeSerializedNFAWords(&handle, words)
    }

    /// The image's arrays in the file's order: nodes, transitions, targets, epsilon transitions' targets, actions.
    private static func writeImage(of nfa: borrowing NFA, to image: inout ImageWriter) {
        // A node's six words and a transition's three are its fields in the image's order; a transition's third word
        // is its first and last characters and two bytes of padding.
        appendArray(nfa.nodeWords.span, to: &image)
        appendArray(nfa.transitionWords.span, to: &image)
        appendArray(nfa.targets.span, to: &image)
        appendArray(nfa.epsilonTransitionsTargets.span, to: &image)
        let actions = nfa.actions.span
        for index in actions.indices {
            image.append(actions[index])
        }
    }

    private static func appendArray(_ words: Span<UInt32>, to image: inout ImageWriter) {
        for index in words.indices {
            image.append(words[index])
        }
    }

    /// The bytes of an image the buffer keeps, little-endian, each value stored in place at the next offset.
    private struct ImageWriter: ~Copyable {
        private var bytes: ByteVector
        private var offset = 0

        /// Makes `bytes` `size` zero bytes, in its storage, which grows only if it is smaller.
        init(reusing bytes: consuming ByteVector, size: Int) {
            self.bytes = bytes
            self.bytes.replaceAllWithZeroes(count: size)
        }

        /// The bytes, for the image to keep.
        consuming func take() -> ByteVector {
            assert(offset == bytes.count)
            return bytes
        }

        mutating func append<T: FixedWidthInteger>(_ value: T) {
            var elements = bytes.mutableSpan
            for byteIndex in 0..<MemoryLayout<T>.size {
                elements[offset + byteIndex] = UInt8(truncatingIfNeeded: value >> (8 * byteIndex))
            }
            offset += MemoryLayout<T>.size
        }
    }

    var root: UInt32 {
        precondition(nodeCount > 0)
        return 0
    }

    /// The buffer the image was built in, for the next NFA's.
    consuming func takeImageBuffer() -> ByteVector {
        bufferedImage
    }

    /// The image's bytes, from the buffer or the mapping, for reading the NFA through.
    var view: View {
        @_lifetime(borrow self)
        get {
            let layout = View.Layout(
                transitionsOffset: transitionsOffset,
                targetsOffset: targetsOffset,
                epsilonTransitionsTargetsOffset: epsilonTransitionsTargetsOffset,
                actionsOffset: actionsOffset
            )
            if bufferedImage.count != 0 {
                return View(bytes: bufferedImage.span, layout: layout)
            }
            return View(bytes: mapping.span(), layout: layout)
        }
    }

    /// Reads the NFA's nodes, transitions, targets and actions out of its image, which it borrows.
    struct View: ~Escapable {
        struct Layout {
            let transitionsOffset: Int
            let targetsOffset: Int
            let epsilonTransitionsTargetsOffset: Int
            let actionsOffset: Int
        }

        private let bytes: Span<UInt8>
        private let layout: Layout

        @_lifetime(copy bytes)
        fileprivate init(bytes: Span<UInt8>, layout: Layout) {
            self.bytes = bytes
            self.layout = layout
        }

        // The offsets below are computed unchecked because they cannot wrap: an index is a UInt32, so an index
        // times a record's size stays below 2^37, and the layout's offsets lie inside the image.

        func node(at index: UInt32) -> ImmutableNFANode {
            // The node's bounds are checked once; its fields are at constant offsets inside it.
            let offset = Int(index) &* SerializedNFA.nodeSize
            let node = bytes.extracting(offset..<offset &+ SerializedNFA.nodeSize)
            return ImmutableNFANode(
                rangesStart: Self.load(node, at: 0),
                rangesEnd: Self.load(node, at: 4),
                epsilonTransitionTargetsStart: Self.load(node, at: 8),
                epsilonTransitionTargetsEnd: Self.load(node, at: 12),
                actionStart: Self.load(node, at: 16),
                actionEnd: Self.load(node, at: 20)
            )
        }

        func epsilonTransitionsTarget(at index: UInt32) -> UInt32 {
            load(at: layout.epsilonTransitionsTargetsOffset &+ Int(index) &* 4)
        }

        func target(at index: UInt32) -> UInt32 {
            load(at: layout.targetsOffset &+ Int(index) &* 4)
        }

        func action(at index: UInt32) -> UInt64 {
            load(at: layout.actionsOffset &+ Int(index) &* 8)
        }

        func transition(at index: UInt32) -> (first: UInt8, last: UInt8, data: Range<UInt32>) {
            let offset = layout.transitionsOffset &+ Int(index) &* SerializedNFA.transitionSize
            let transition = bytes.extracting(offset..<offset &+ SerializedNFA.transitionSize)
            let targets: Range<UInt32> = Self.load(transition, at: 0)..<Self.load(transition, at: 4)
            return (first: Self.load(transition, at: 8), last: Self.load(transition, at: 9), data: targets)
        }

        /// Reads a little-endian integer, checking the bounds once for its bytes rather than once per byte.
        private func load<T: FixedWidthInteger>(at offset: Int) -> T {
            Self.load(bytes, at: offset)
        }

        private static func load<T: FixedWidthInteger>(_ bytes: Span<UInt8>, at offset: Int) -> T {
            let valueBytes = bytes.extracting(offset..<offset + MemoryLayout<T>.size)
            var value: T = 0
            for byteIndex in valueBytes.indices {
                value |= T(truncatingIfNeeded: valueBytes[byteIndex]) &<< (8 &* byteIndex)
            }
            return value
        }
    }
}

/// The folder of a compile's temporary NFA files.
///
/// It is looked up once per compile, and again when TMPDIR no longer names it, when creating a file in it fails (one
/// retry), and for every NFA once a lookup has returned a different folder. Looking it up once per compile saves a
/// lookup for each NFA after the first.
struct TemporaryNFAFolder: ~Copyable {
    private var folder: WTF.String?
    private var firstFolder: WTF.String?
    private var looksUpPerNFA = false
    private let filePrefix = WTF.String(swiftString: "SerializedNFA")

    /// Creates the next NFA's file and passes its path and handle to `body`, or returns false without calling it when
    /// `openTemporaryFileInDirectory` fails.
    mutating func withNewFile(_ body: (WTF.String, inout WTF.FileSystemImpl.FileHandle) -> Void) -> Bool {
        if !looksUpPerNFA, let folder, WebCore.ContentExtensions.temporaryDirectoryEnvironmentVariableEquals(folder),
            Self.create(in: folder, prefix: filePrefix, body)
        {
            return true
        }
        guard let folder = lookUp() else {
            return false
        }
        return Self.create(in: folder, prefix: filePrefix, body)
    }

    private mutating func lookUp() -> WTF.String? {
        let found = WTF.FileSystemImpl.defaultTemporaryFileDirectory()
        guard !found.isEmpty() else {
            folder = nil
            return nil
        }
        if let firstFolder {
            looksUpPerNFA = looksUpPerNFA || !Self.haveEqualCodeUnits(firstFolder, found)
        } else {
            firstFolder = found
        }
        folder = found
        return found
    }

    private static func create(
        in folder: WTF.String,
        prefix: WTF.String,
        _ body: (WTF.String, inout WTF.FileSystemImpl.FileHandle) -> Void
    ) -> Bool {
        var file = WTF.FileSystemImpl.openTemporaryFileInDirectory(prefix, folder)
        guard file.second.isValid() else {
            return false
        }
        body(file.first, &file.second)
        return true
    }

    /// Whether the strings' code units are equal, as WTF's equal compares them, read in place.
    private static func haveEqualCodeUnits(_ a: WTF.String, _ b: WTF.String) -> Bool {
        let count = codeUnitCount(of: a)
        guard count == codeUnitCount(of: b) else {
            return false
        }
        for index in 0..<count where codeUnit(of: a, at: index) != codeUnit(of: b, at: index) {
            return false
        }
        return true
    }

    private static func codeUnitCount(of string: WTF.String) -> Int {
        if string.is8Bit() {
            let latin1: Span<WTF.Latin1Character> = string.span8()
            return latin1.count
        }
        let utf16: Span<UInt16> = string.checkedSpan16()
        return utf16.count
    }

    private static func codeUnit(of string: WTF.String, at index: Int) -> UInt16 {
        if string.is8Bit() {
            let latin1: Span<WTF.Latin1Character> = string.span8()
            return UInt16(latin1[index].value)
        }
        let utf16: Span<UInt16> = string.checkedSpan16()
        return utf16[index]
    }
}
