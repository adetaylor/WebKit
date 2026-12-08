// Copyright (C) 1999 Lars Knoll (knoll@kde.org)
//           (C) 1999 Antti Koivisto (koivisto@kde.org)
//           (C) 2001 Dirk Mueller (mueller@kde.org)
// Copyright (C) 2004-2017 Apple Inc. All rights reserved.
// Copyright (C) 2026 Apple Inc. All rights reserved.
//           (C) 2006 Alexey Proskuryakov (ap@nypop.com)
// Copyright (C) 2008 Torch Mobile Inc. All rights reserved. (http://www.torchmobile.com/)
//
// This library is free software; you can redistribute it and/or
// modify it under the terms of the GNU Library General Public
// License as published by the Free Software Foundation; either
// version 2 of the License, or (at your option) any later version.
//
// This library is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
// Library General Public License for more details.
//
// You should have received a copy of the GNU Library General Public License
// along with this library; see the file COPYING.LIB.  If not, write to
// the Free Software Foundation, Inc., 51 Franklin Street, Fifth Floor,
// Boston, MA 02110-1301, USA.

// Copyright (C) 2010 Google Inc. All rights reserved.
// Copyright (C) 2012-2024 Apple Inc. All rights reserved.
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions are
// met:
//
//     * Redistributions of source code must retain the above copyright
// notice, this list of conditions and the following disclaimer.
//     * Redistributions in binary form must reproduce the above
// copyright notice, this list of conditions and the following disclaimer
// in the documentation and/or other materials provided with the
// distribution.
//     * Neither the name of Google Inc. nor the names of its
// contributors may be used to endorse or promote products derived from
// this software without specific prior written permission.
//
// THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
// "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
// LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
// A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
// OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
// SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
// LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
// DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
// THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
// OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

internal import WebCore_Private.Core.FormDataBuilder
internal import wtf.Core.CryptographicallyRandomNumber
internal import wtf.Core.Vector
internal import wtf.Core.text.WTFString

// Swift operators import every visible C++ operator of the same name; these modules define reference types that some of
// them name (rdar://192229293).
#if canImport(JavaScriptCore_Private) // Not a module outside Apple platforms, where the headers are textual.
internal import JavaScriptCore_Private.Cxx.DOMJITCallDOMGetterSnippet
internal import JavaScriptCore_Private.Cxx.Snippet
internal import JavaScriptCore_Private.Cxx.WasmCalleeGroup
internal import JavaScriptCore_Private.Cxx.WasmInstanceAnchor
internal import JavaScriptCore_Private.Cxx.WasmModule
internal import JavaScriptCore_Private.Cxx.WasmModuleDebugInfo
#endif

extension WebCore.FormDataBuilder {
    @inline(always)
    private static func append(_ buffer: inout Bytes, _ byte: UInt8) {
        buffer.append(consuming: byte)
    }

    @inline(always)
    private static func append(_ buffer: inout Bytes, _ bytes: Span<UInt8>) {
        for i in bytes.indices {
            buffer.append(consuming: bytes[i])
        }
    }

    // The optimizer folds this loop into stores only for literals under 16 bytes; longer ones use their utf8.span.
    @inline(always)
    private static func append(_ buffer: inout Bytes, _ literal: Swift.String) {
        for byte in literal.utf8 {
            buffer.append(consuming: byte)
        }
    }

    // CChar is Int8 on Apple platforms and UInt8 on some others; truncatingIfNeeded keeps the bits for either.
    @inline(always)
    private static func appendCCharacters(_ buffer: inout Bytes, _ characters: Span<CChar>) {
        for i in characters.indices {
            buffer.append(consuming: UInt8(truncatingIfNeeded: characters[i]))
        }
    }

    private static func appendQuoted(_ buffer: inout Bytes, _ string: Span<UInt8>) {
        // Append a string as a quoted value, escaping quotes and line breaks.
        // FIXME: Is it correct to use percent escaping here? When this code was originally written,
        // other browsers were not encoding these characters, so someone should test servers or do
        // research to find out if there is an encoding form that works well.
        // FIXME: If we want to use percent escaping sensibly, we need to escape "%" characters too.
        for i in string.indices {
            let character = string[i]
            switch character {
            case 0x0A:
                append(&buffer, "%0A")
            case 0x0D:
                append(&buffer, "%0D")
            case UInt8(ascii: "\""):
                append(&buffer, "%22")
            default:
                append(&buffer, character)
            }
        }
    }

    @inline(always)
    private static func isASCIIAlphanumeric(_ character: UInt8) -> Bool {
        switch character {
        case UInt8(ascii: "0")...UInt8(ascii: "9"),
            UInt8(ascii: "A")...UInt8(ascii: "Z"),
            UInt8(ascii: "a")...UInt8(ascii: "z"):
            return true
        default:
            return false
        }
    }

    @inline(always)
    private static func upperHexDigit(_ nibble: UInt8) -> UInt8 {
        nibble < 10 ? UInt8(ascii: "0") + nibble : UInt8(ascii: "A") + (nibble - 10)
    }

    // Reserves room for escaping only up to 1 MB of input, so a large input cannot exceed Vector's 2^31-1 capacity.
    @inline(always)
    private static func escapedCapacity(_ count: Int) -> Int {
        count <= 1 << 20 ? 3 * count : count
    }

    // https://url.spec.whatwg.org/#concept-urlencoded-byte-serializer
    private static func appendFormURLEncoded(_ buffer: inout Bytes, _ string: Span<UInt8>) {
        for i in string.indices {
            let character = string[i]
            if isASCIIAlphanumeric(character)
                || character == UInt8(ascii: "-") || character == UInt8(ascii: ".")
                || character == UInt8(ascii: "_") || character == UInt8(ascii: "*")
            {
                append(&buffer, character)
            } else if character == UInt8(ascii: " ") {
                append(&buffer, UInt8(ascii: "+"))
            } else if character == 0x0A {
                // FIXME: Unclear exactly where this rule about normalizing line endings to CRLF comes from.
                append(&buffer, "%0D%0A")
            } else if character == 0x0D {
                var isFollowedByLF = false
                if i + 1 < string.count {
                    isFollowedByLF = string[i + 1] == 0x0A
                }
                if !isFollowedByLF {
                    append(&buffer, "%0D%0A")
                }
            } else {
                append(&buffer, UInt8(ascii: "%"))
                append(&buffer, upperHexDigit(character >> 4))
                append(&buffer, upperHexDigit(character & 0x0F))
            }
        }
    }

    // Blob::isNormalizedContentType(const ASCIICString&), which exists only when ASSERT_ENABLED.
    private static func isNormalizedContentType(_ contentType: WTF.ASCIICString) -> Bool {
        // FIXME: Do we really want to treat the empty string and null string as valid content types?
        let characters: Span<CChar> = contentType.span()
        for i in characters.indices {
            let character = UInt8(truncatingIfNeeded: characters[i])
            if character < 0x20 || character > 0x7E {
                return false
            }
            if character >= UInt8(ascii: "A") && character <= UInt8(ascii: "Z") {
                return false
            }
        }
        return true
    }

    // MARK: - Multi-part form data

    /// Returns a new random multipart boundary string.
    @cxx
    @implementation
    public static func generateUniqueBoundaryString() -> Bytes {
        // The RFC 2046 spec says the alphanumeric characters plus the
        // following characters are legal for boundaries:  '()+_,-./:=?
        // However the following characters, though legal, cause some sites
        // to fail: (),./:=+
        // Note that our algorithm makes it twice as much likely for 'A' or 'B'
        // to appear in the boundary string, because 0x41 and 0x42 are present in
        // the below array twice.
        let alphaNumericEncodingMap: [UInt8] = [
            0x41, 0x42, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48,
            0x49, 0x4A, 0x4B, 0x4C, 0x4D, 0x4E, 0x4F, 0x50,
            0x51, 0x52, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58,
            0x59, 0x5A, 0x61, 0x62, 0x63, 0x64, 0x65, 0x66,
            0x67, 0x68, 0x69, 0x6A, 0x6B, 0x6C, 0x6D, 0x6E,
            0x6F, 0x70, 0x71, 0x72, 0x73, 0x74, 0x75, 0x76,
            0x77, 0x78, 0x79, 0x7A, 0x30, 0x31, 0x32, 0x33,
            0x34, 0x35, 0x36, 0x37, 0x38, 0x39, 0x41, 0x42,
        ]

        var boundary = Bytes()
        boundary.reserveCapacity(22 + 16)

        // Start with an informative prefix.
        append(&boundary, "----WebKitFormBoundary".utf8.span)

        // Append 16 random 7-bit ASCII alphanumeric characters.
        // cryptographicallyRandomUnitInterval() is cryptographicallyRandomNumber<unsigned>() / 2^32, so this
        // recovers that number exactly.
        for _ in 0..<4 {
            let randomness = UInt32(WTF.cryptographicallyRandomUnitInterval() * 4294967296.0)
            boundary.append(consuming: alphaNumericEncodingMap[Int((randomness >> 24) & 0x3F)])
            boundary.append(consuming: alphaNumericEncodingMap[Int((randomness >> 16) & 0x3F)])
            boundary.append(consuming: alphaNumericEncodingMap[Int((randomness >> 8) & 0x3F)])
            boundary.append(consuming: alphaNumericEncodingMap[Int(randomness & 0x3F)])
        }

        return boundary
    }

    /// Returns a boundary line and the start of a Content-Disposition header for `name`.
    @cxx
    @implementation
    public static func beginMultiPartHeader(_ boundary: Bytes, _ name: Bytes) -> Bytes {
        withExtendedLifetime(boundary) {
            withExtendedLifetime(name) {
                let boundaryBytes: Span<UInt8> = boundary.span()
                let nameBytes: Span<UInt8> = name.span()
                var buffer = Bytes()
                buffer.reserveCapacity(boundaryBytes.count + 4 + 38 + escapedCapacity(nameBytes.count) + 1)
                appendBoundaryLine(&buffer, boundaryBytes, false)

                // FIXME: This loses data irreversibly if the input name includes characters you can't encode
                // in the website's character set.
                append(&buffer, "Content-Disposition: form-data; name=\"".utf8.span)
                appendQuoted(&buffer, nameBytes)
                append(&buffer, UInt8(ascii: "\""))
                return buffer
            }
        }
    }

    /// Returns `--boundary` (or `--boundary--` if `isLastBoundary`) followed by CRLF.
    @cxx
    @implementation
    public static func addBoundaryToMultiPartHeader(_ boundary: Bytes, _ isLastBoundary: Bool) -> Bytes {
        withExtendedLifetime(boundary) {
            let boundaryBytes: Span<UInt8> = boundary.span()
            var buffer = Bytes()
            buffer.reserveCapacity(boundaryBytes.count + 6)
            appendBoundaryLine(&buffer, boundaryBytes, isLastBoundary)
            return buffer
        }
    }

    @inline(always)
    private static func appendBoundaryLine(_ buffer: inout Bytes, _ boundary: Span<UInt8>, _ isLastBoundary: Bool) {
        append(&buffer, "--")
        append(&buffer, boundary)

        if isLastBoundary {
            append(&buffer, "--")
        }

        append(&buffer, "\r\n")
    }

    /// Returns `; filename="..."` for a filename already encoded with the form's TextEncoding.
    @cxx
    @implementation
    public static func addEncodedFilenameToMultiPartHeader(_ encodedFilename: Bytes) -> Bytes {
        withExtendedLifetime(encodedFilename) {
            let encodedFilenameBytes: Span<UInt8> = encodedFilename.span()
            var buffer = Bytes()
            buffer.reserveCapacity(12 + escapedCapacity(encodedFilenameBytes.count) + 1)
            append(&buffer, "; filename=\"")
            appendQuoted(&buffer, encodedFilenameBytes)
            append(&buffer, UInt8(ascii: "\""))
            return buffer
        }
    }

    /// Returns a Content-Type header line. `mimeType` must be normalized.
    @cxx
    @implementation
    public static func addContentTypeToMultiPartHeader(_ mimeType: WTF.ASCIICString) -> Bytes {
        assert(isNormalizedContentType(mimeType))
        return withExtendedLifetime(mimeType) {
            let mimeTypeCharacters: Span<CChar> = mimeType.span()
            var buffer = Bytes()
            buffer.reserveCapacity(16 + mimeTypeCharacters.count)
            append(&buffer, "\r\nContent-Type: ".utf8.span)
            appendCCharacters(&buffer, mimeTypeCharacters)
            return buffer
        }
    }

    /// Returns the blank line that terminates a multi-part header.
    @cxx
    @implementation
    public static func finishMultiPartHeader() -> Bytes {
        var buffer = Bytes()
        buffer.reserveCapacity(4)
        append(&buffer, "\r\n\r\n")
        return buffer
    }

    // MARK: - Non-multi-part form data

    /// Returns a `key=value` pair, as a text/plain line or as application/x-www-form-urlencoded, preceded by `&`
    /// unless it is the first pair.
    @cxx
    @implementation
    public static func addKeyValuePairAsFormData(
        _ isFirstPair: Bool,
        _ key: Bytes,
        _ value: Bytes,
        _ encodingType: WebCore.FormData.EncodingType
    ) -> Bytes {
        withExtendedLifetime(key) {
            withExtendedLifetime(value) {
                let keyBytes: Span<UInt8> = key.span()
                let valueBytes: Span<UInt8> = value.span()
                var buffer = Bytes()
                if encodingType == .TextPlain {
                    buffer.reserveCapacity(keyBytes.count + valueBytes.count + 3)
                    append(&buffer, keyBytes)
                    append(&buffer, UInt8(ascii: "="))
                    append(&buffer, valueBytes)
                    append(&buffer, "\r\n")
                } else {
                    buffer.reserveCapacity(1 + escapedCapacity(keyBytes.count) + 1 + escapedCapacity(valueBytes.count))
                    if !isFirstPair {
                        append(&buffer, UInt8(ascii: "&"))
                    }
                    appendFormURLEncoded(&buffer, keyBytes)
                    append(&buffer, UInt8(ascii: "="))
                    appendFormURLEncoded(&buffer, valueBytes)
                }
                return buffer
            }
        }
    }

    /// Returns the bytes of `string` as application/x-www-form-urlencoded.
    @cxx
    @implementation
    public static func encodeStringAsFormData(_ string: WTF.UTF8CString) -> Bytes {
        withExtendedLifetime(string) {
            let bytes: Span<UInt8> = string.span()
            var buffer = Bytes()
            buffer.reserveCapacity(escapedCapacity(bytes.count))
            appendFormURLEncoded(&buffer, bytes)
            return buffer
        }
    }
}
